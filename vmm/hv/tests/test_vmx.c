/*
 * The Mac backend (vmx.c) against a made-up Hypervisor.framework. A script of exits takes the place of the
 * processor: each step sets what an exit leaves behind, and the VMM's calls into the framework until it enters the
 * guest again are counted, since every one of them is a trip into the host's kernel.
 */
#include <fcntl.h>
#include <pthread.h>
#include <sys/param.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>
#include <Hypervisor/hv.h>
#include <Hypervisor/hv_vmx.h>
#include <xhyve/support/misc.h>
#include <xhyve/support/specialreg.h>
#include <xhyve/vmm/vmm.h>
#include <xhyve/vmm/x86.h>
#include <xhyve/vmm/vmm_lapic.h>
#include "check.h"

#define VA 0xffffff8000000000ull
#define CODE 0x10000ull
#define APIC (VA + 0xfee00000ull)
#define VECTOR 0xdd
#define STI_BLOCKING 1
#define UNKNOWN_EXIT 57
#define INTR_WINDOW (1u << 2)

void uvm_dump_vcpus(void);

void uvm_kboot_cr0(int cpu, uint64_t efer, uint64_t cr0) { (void)cpu, (void)efer, (void)cr0; }
void uvm_ahead_saw(uint64_t gpa) { (void)gpa; }
bool bootrom_contains_gpa(uint64_t gpa) { (void)gpa; return (false); }
void *bootrom_gpa2hva(uint64_t gpa, size_t size) { (void)gpa, (void)size; return (NULL); }
void uvm_kvm_memory(void *p, size_t size) { (void)p, (void)size; }

int
sysctlbyname(const char *name, void *value, size_t *size, void *new, size_t new_size)
{
	(void)name, (void)new, (void)new_size;
	memset(value, 0, *size);
	*(uint32_t *)value = 1000000000;
	return (0);
}

static uint64_t vmcs[0x8000], regs[HV_X86_REGISTERS_MAX];
static unsigned reads, writes, registers, runs;
static uint32_t read_log[64];
static uint8_t *memory;
static struct vm *vm;
static pthread_t guest_thread;
static bool interrupted, busy;

hv_return_t hv_vm_create(hv_vm_options_t f) { (void)f; return (0); }
hv_return_t hv_vm_destroy(void) { return (0); }
hv_return_t hv_vm_map(hv_uvaddr_t u, hv_gpaddr_t g, size_t s, hv_memory_flags_t f) { (void)g, (void)s, (void)f; memory = (void *)(uintptr_t)u; return (0); }
hv_return_t hv_vm_unmap(hv_gpaddr_t g, size_t s) { (void)g, (void)s; return (0); }
hv_return_t hv_vm_protect(hv_gpaddr_t g, size_t s, hv_memory_flags_t f) { (void)g, (void)s, (void)f; return (0); }
hv_return_t hv_vcpu_create(hv_vcpuid_t *v, hv_vcpu_options_t f) { (void)f; *v = 0; return (0); }
hv_return_t hv_vcpu_destroy(hv_vcpuid_t v) { (void)v; return (0); }
hv_return_t hv_vcpu_interrupt(hv_vcpuid_t *v, unsigned n) { (void)v, (void)n; __atomic_store_n(&interrupted, true, __ATOMIC_SEQ_CST); return (0); }
hv_return_t hv_vcpu_flush(hv_vcpuid_t v) { (void)v; return (0); }
hv_return_t hv_vcpu_invalidate_tlb(hv_vcpuid_t v) { (void)v; return (0); }
hv_return_t hv_vcpu_enable_native_msr(hv_vcpuid_t v, uint32_t m, _Bool e) { (void)v, (void)m, (void)e; return (0); }
hv_return_t hv_vcpu_read_msr(hv_vcpuid_t v, uint32_t m, uint64_t *x) { (void)v, (void)m; *x = 0; return (0); }
hv_return_t hv_vcpu_write_msr(hv_vcpuid_t v, uint32_t m, uint64_t x) { (void)v, (void)m, (void)x; return (0); }
hv_return_t hv_vcpu_read_fpstate(hv_vcpuid_t v, void *b, size_t s) { (void)v; memset(b, 0, s); return (0); }
hv_return_t hv_vcpu_write_fpstate(hv_vcpuid_t v, const void *b, size_t s) { (void)v, (void)b, (void)s; return (0); }
hv_return_t hv_vmx_read_capability(hv_vmx_capability_t c, uint64_t *x) { (void)c; *x = 0xffffffff00000000ull; return (0); }
hv_return_t hv_vmx_vcpu_set_apic_address(hv_vcpuid_t v, hv_gpaddr_t g) { (void)v, (void)g; return (0); }

hv_return_t
hv_vmx_vcpu_read_vmcs(hv_vcpuid_t v, uint32_t field, uint64_t *x)
{
	(void)v;
	CHECK(pthread_equal(pthread_self(), guest_thread));
	read_log[reads++ % 64] = field;
	*x = vmcs[field];
	return (0);
}

hv_return_t
hv_vmx_vcpu_write_vmcs(hv_vcpuid_t v, uint32_t field, uint64_t x)
{
	(void)v;
	writes++;
	vmcs[field] = x;
	return (0);
}

hv_return_t
hv_vcpu_read_register(hv_vcpuid_t v, hv_x86_reg_t r, uint64_t *x)
{
	(void)v;
	registers++;
	*x = regs[r];
	return (0);
}

hv_return_t
hv_vcpu_write_register(hv_vcpuid_t v, hv_x86_reg_t r, uint64_t x)
{
	(void)v;
	registers++;
	regs[r] = x;
	return (0);
}

struct step {
	const char *name;
	uint32_t reason;
	unsigned limit;			/* calls into the framework */
	uint64_t qualification;
	const char *code;
	unsigned length;
	uint64_t rax, rcx, rdi;
	unsigned blocking;		/* in the shadow of sti */
	bool stays;			/* the instruction does not count as done */
	bool pending;			/* an interrupt arrives during the exit */
	bool busy;			/* runs until the VMM interrupts it */
	bool wants_vector, wants_window;
	bool wants_no_shadow;
	uint64_t rflags;
	uint64_t wants_rax;
	uint32_t wants_event;
};

static const struct step *now;
static bool log_calls;

static void
lapic(unsigned reg, uint32_t value)
{
	bool retu = false;

	CHECK(lapic_mmio_write(vm, 0, 0xfee00000 + reg, value, 4, &retu) == 0);
}

static void
finish(const struct step *s)
{
	unsigned calls = reads + writes + registers;
	uint64_t next = VA + CODE + (s->stays ? 0 : s->length);
	uint32_t event = (uint32_t)vmcs[VMCS_CTRL_VMENTRY_IRQ_INFO];

	printf("  %-46s %2u reads, %u writes, %u registers\n", s->name, reads, writes, registers);
	if (log_calls)
		for (unsigned i = 0; i < reads; i++)
			printf("    %#x\n", read_log[i]);
	CHECK(vmcs[VMCS_GUEST_RIP] == next);
	CHECK(!s->wants_rax || regs[HV_X86_RAX] == s->wants_rax);
	CHECK(!s->wants_event || event == s->wants_event);
	CHECK(s->wants_vector == (event == (0x80000000u | VECTOR)));
	CHECK(!s->wants_no_shadow || !(vmcs[VMCS_GUEST_INTERRUPTIBILITY] & 3));
	CHECK(s->wants_window == !!(vmcs[VMCS_CTRL_CPU_BASED] & INTR_WINDOW));
	if (s->wants_vector) {
		CHECK(!(vmcs[VMCS_GUEST_INTERRUPTIBILITY] & 3));
		lapic(0xb0, 0);
	}
	CHECK(calls <= s->limit);
}

hv_return_t
hv_vcpu_run(hv_vcpuid_t v)
{
	(void)v;
	if (now->name != NULL && ++runs > 1)
		finish(now++);
	vmcs[VMCS_CTRL_VMENTRY_IRQ_INFO] &= 0x7fffffff;
	vmcs[VMCS_RO_VMEXIT_IRQ_INFO] = 0;
	vmcs[VMCS_GUEST_RIP] = VA + CODE;
	if (now->name == NULL) {
		vmcs[VMCS_RO_EXIT_REASON] = UNKNOWN_EXIT;
		return (0);
	}
	__atomic_store_n(&busy, now->busy, __ATOMIC_SEQ_CST);
	while (now->busy && !__atomic_load_n(&interrupted, __ATOMIC_SEQ_CST))
		usleep(100);
	if (now->code)
		memcpy(memory + CODE, now->code, now->length);
	vmcs[VMCS_RO_EXIT_REASON] = now->reason;
	vmcs[VMCS_RO_EXIT_QUALIFIC] = now->qualification;
	vmcs[VMCS_RO_VMEXIT_INSTR_LEN] = now->length;
	vmcs[VMCS_GUEST_PHYSICAL_ADDRESS] = now->rdi - VA;
	vmcs[VMCS_RO_GUEST_LIN_ADDR] = now->rdi;
	vmcs[VMCS_GUEST_INTERRUPTIBILITY] = now->blocking;
	vmcs[VMCS_GUEST_RFLAGS] = now->rflags ? now->rflags : 0x202;
	regs[HV_X86_RAX] = now->rax;
	regs[HV_X86_RCX] = now->rcx;
	regs[HV_X86_RDI] = now->rdi;
	if (now->pending)
		CHECK(lapic_intr_edge(vm, 0, VECTOR) == 0);
	reads = writes = registers = 0;
	return (0);
}

static void
play(const struct step *script)
{
	struct vm_exit exit;

	now = script;
	runs = 0;
	do
		CHECK(vcpu_set_state(vm, 0, VCPU_FROZEN, true) == 0 && vm_run(vm, 0, &exit) == 0 && vcpu_set_state(vm, 0, VCPU_IDLE, false) == 0);
	while (now->name != NULL);
}

static void
set_up(void)
{
	guest_thread = pthread_self();
	CHECK(vmm_init() == 0 && vm_create(&vm) == 0 && vm_malloc(vm, 0, 1 << 20) == 0);
	CHECK(vcpu_create(vm, 0) == 0 && vm_activate_cpu(vm, 0) == 0);
	uint64_t *pml4 = (void *)(memory + 0x1000), *pdpt = (void *)(memory + 0x2000), *pd = (void *)(memory + 0x3000);
	pml4[511] = 0x2003;
	pdpt[0] = 0x3003;
	pd[0] = 0x83;
	pdpt[3] = 0xc0000083;
	vmcs[VMCS_GUEST_CR0] = CR0_PG | CR0_PE | CR0_NE;
	vmcs[VMCS_GUEST_CR3] = 0x1000;
	vmcs[VMCS_GUEST_CR4] = CR4_PAE;
	vmcs[VMCS_GUEST_IA32_EFER] = EFER_LMA | EFER_LME;
	vmcs[VMCS_GUEST_CS] = 8;
	vmcs[VMCS_GUEST_CS_AR] = 0xa09b;
	vmcs[VMCS_GUEST_SS_AR] = 0xc093;
	vmcs[VMCS_GUEST_RFLAGS] = 0x202;
	lapic(0xf0, 0x1ff);
	lapic(0x320, 0x100dd);
	lapic(0x3e0, 0xb);
}

static void
test_exits(void)
{
	static const struct step script[] = {
		{ "local APIC: read a register", .reason = VMX_REASON_EPT_VIOLATION, .qualification = 0x181, .code = "\x8b\x07", .length = 2,
		  .rdi = APIC + 0x320, .wants_rax = 0x100dd, .limit = 11 },
		{ "local APIC: write a register", .reason = VMX_REASON_EPT_VIOLATION, .qualification = 0x182, .code = "\x89\x07", .length = 2,
		  .rdi = APIC + 0x320, .rax = 0x100dd, .limit = 11 },
		{ "x2APIC: read a register", .reason = VMX_REASON_RDMSR, .code = "\x0f\x32", .length = 2, .rcx = 0x832, .limit = 7 },
		{ "x2APIC: write a register", .reason = VMX_REASON_WRMSR, .code = "\x0f\x30", .length = 2, .rcx = 0x832, .rax = 0x100dd, .limit = 7 },
		{ "vmcall: #UD in the guest", .reason = VMX_REASON_VMCALL, .code = "\x0f\x01\xc1", .length = 3, .stays = true,
		  .wants_event = 0x80000306, .limit = 12 },
		{ "cpuid", .reason = VMX_REASON_CPUID, .code = "\x0f\xa2", .length = 2, .rax = 0x40000000, .wants_rax = 0x40000010, .limit = 12 },
		{ "port write", .reason = VMX_REASON_IO, .qualification = 0x3f80000, .code = "\xee", .length = 1, .limit = 6 },
		{ "host interrupt", .reason = VMX_REASON_IRQ, .stays = true, .limit = 3 },
		{ "host interrupt, one for the guest", .reason = VMX_REASON_IRQ, .stays = true, .pending = true, .wants_vector = true, .limit = 7 },
		{ "the same after sti", .reason = VMX_REASON_IRQ, .stays = true, .pending = true, .blocking = STI_BLOCKING, .wants_window = true, .limit = 6 },
		{ "the guest can take it now", .reason = 7, .stays = true, .wants_vector = true, .limit = 8 },
		{ "cpuid after sti, an interrupt waits", .reason = VMX_REASON_CPUID, .code = "\x0f\xa2", .length = 2, .blocking = STI_BLOCKING,
		  .pending = true, .wants_vector = true, .limit = 17 },
		{ "hlt after sti, an interrupt waits", .reason = VMX_REASON_HLT, .code = "\xf4", .length = 1, .blocking = STI_BLOCKING,
		  .pending = true, .wants_vector = true, .wants_no_shadow = true, .limit = 11 },
		{ "one arrives with interrupts off", .reason = VMX_REASON_IRQ, .stays = true, .rflags = 2, .pending = true, .wants_window = true, .limit = 5 },
		{ "sti; hlt while it waits", .reason = VMX_REASON_HLT, .code = "\xf4", .length = 1, .blocking = STI_BLOCKING,
		  .wants_window = true, .wants_no_shadow = true, .limit = 9 },
		{ "sti; cpuid while it waits", .reason = VMX_REASON_CPUID, .code = "\x0f\xa2", .length = 2, .blocking = STI_BLOCKING,
		  .wants_window = true, .wants_no_shadow = true, .limit = 14 },
		{ "it gets in", .reason = 7, .stays = true, .wants_vector = true, .limit = 8 },
		{ NULL },
	};

	play(script);
}

/* A guest that shows nothing: the dump interrupts it to see where it is. */
static void *
dump(void *text)
{
	int out = dup(2);
	FILE *f = tmpfile();

	while (((char *)text)[0] == 'w' && !__atomic_load_n(&busy, __ATOMIC_SEQ_CST))
		usleep(100);
	dup2(fileno(f), 2);
	uvm_dump_vcpus();
	dup2(out, 2);
	rewind(f);
	((char *)text)[fread(text, 1, 4095, f)] = 0;
	return (NULL);
}

__attribute__((unused)) static void
test_dump(void)
{
	static const struct step script[] = {
		{ "busy until the dump", .reason = VMX_REASON_IRQ, .stays = true, .busy = true, .limit = 9 },
		{ NULL },
	};
	char text[4096] = "wait";
	pthread_t t;

	interrupted = false;
	pthread_create(&t, NULL, dump, text);
	play(script);
	pthread_join(t, NULL);
	CHECK(strstr(text, "vcpu0 cs=0x8 base=0 cr0=0x80000021 rflags=0x202 activity=0 intr=0") != NULL);
	CHECK(strstr(text, "io ports: 0x3f8=1") != NULL);
	pthread_create(&t, NULL, dump, text);
	pthread_join(t, NULL);
	CHECK(strstr(text, "vcpu0 exits=") != NULL && strstr(text, "cs=") == NULL);
}

int
main(int argc, char **argv)
{
	(void)argv;
	log_calls = argc > 1;
	setvbuf(stdout, NULL, _IOLBF, 0);
	/* It prints a line for every control bit that may be either. */
	int out = dup(1), null = open("/dev/null", O_WRONLY);
	dup2(null, 1);
	set_up();
	fflush(stdout);
	dup2(out, 1);
	RUN(test_exits());
#ifndef __SANITIZE_THREAD__	/* it reads other threads' counters on purpose */
	RUN(test_dump());
#endif
	return (0);
}
