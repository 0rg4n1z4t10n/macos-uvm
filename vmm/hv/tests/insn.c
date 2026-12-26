#include "insn.h"
#include "check.h"
#include <errno.h>
#include <sys/mman.h>
#include <Hypervisor/hv.h>

extern uint8_t insn_blob[];
extern struct { uint64_t r[16], rflags, pad; uint8_t fx[512]; } insn_state;
void insn_run(void);

__asm__(
"	.pushsection .insn,\"awx\",@progbits\n"
"	.balign 4096\n"
"	.globl insn_blob, insn_run, insn_hole, insn_state, insn_mmio, insn_ram\n"
"insn_blob:\n"
"insn_run:\n"
"	push %rbx; push %rbp; push %r12; push %r13; push %r14; push %r15\n"
"	mov %rsp, insn_host_rsp(%rip)\n"
"	fxrstor insn_state+144(%rip)\n"
"	push insn_state+128(%rip)\n"
"	popfq\n"
"	mov insn_state+0(%rip), %rax\n"
"	mov insn_state+8(%rip), %rcx\n"
"	mov insn_state+16(%rip), %rdx\n"
"	mov insn_state+24(%rip), %rbx\n"
"	mov insn_state+32(%rip), %rsp\n"
"	mov insn_state+40(%rip), %rbp\n"
"	mov insn_state+48(%rip), %rsi\n"
"	mov insn_state+56(%rip), %rdi\n"
"	mov insn_state+64(%rip), %r8\n"
"	mov insn_state+72(%rip), %r9\n"
"	mov insn_state+80(%rip), %r10\n"
"	mov insn_state+88(%rip), %r11\n"
"	mov insn_state+96(%rip), %r12\n"
"	mov insn_state+104(%rip), %r13\n"
"	mov insn_state+112(%rip), %r14\n"
"	mov insn_state+120(%rip), %r15\n"
"insn_hole:\n"
"	.fill 16, 1, 0x90\n"
"	mov %rax, insn_state+0(%rip)\n"
"	mov %rcx, insn_state+8(%rip)\n"
"	mov %rdx, insn_state+16(%rip)\n"
"	mov %rbx, insn_state+24(%rip)\n"
"	mov %rsp, insn_state+32(%rip)\n"
"	mov %rbp, insn_state+40(%rip)\n"
"	mov %rsi, insn_state+48(%rip)\n"
"	mov %rdi, insn_state+56(%rip)\n"
"	mov %r8, insn_state+64(%rip)\n"
"	mov %r9, insn_state+72(%rip)\n"
"	mov %r10, insn_state+80(%rip)\n"
"	mov %r11, insn_state+88(%rip)\n"
"	mov %r12, insn_state+96(%rip)\n"
"	mov %r13, insn_state+104(%rip)\n"
"	mov %r14, insn_state+112(%rip)\n"
"	mov %r15, insn_state+120(%rip)\n"
"	mov insn_host_rsp(%rip), %rsp\n"
"	pushfq\n"
"	pop insn_state+128(%rip)\n"
"	cld\n"
"	fxsave insn_state+144(%rip)\n"
"	pop %r15; pop %r14; pop %r13; pop %r12; pop %rbp; pop %rbx\n"
"	ret\n"
"	.balign 2048\n"
"insn_state: .skip 656\n"
"insn_host_rsp: .skip 8\n"
"	.balign 4096\n"
"insn_mmio: .skip 4096\n"
"insn_ram: .skip 8192\n"
"	.popsection\n");

static struct insn_cpu *cpu;
static struct insn_env *env;
static bool restarted;

void
insn_native(struct insn_cpu *c, const uint8_t *insn, int len)
{
	static bool ready;

	if (!ready)
		CHECK(mprotect(insn_blob, 4096, PROT_READ | PROT_WRITE | PROT_EXEC) == 0);
	ready = true;
	memset(insn_hole, 0x90, 16);
	memcpy(insn_hole, insn, (size_t)len);
	memcpy(&insn_state, c, sizeof(insn_state));
	memcpy(insn_mmio, c->mmio, INSN_MMIO);
	memcpy(insn_ram, c->ram, INSN_RAM);
	insn_run();
	memcpy(c, &insn_state, sizeof(insn_state));
	memcpy(c->mmio, insn_mmio, INSN_MMIO);
	memcpy(c->ram, insn_ram, INSN_RAM);
}

static uint64_t *
reg(enum vm_reg_name name)
{
	static uint64_t other;

	switch (name) {
	case VM_REG_GUEST_RAX: return (&cpu->r[RAX]);
	case VM_REG_GUEST_RCX: return (&cpu->r[RCX]);
	case VM_REG_GUEST_RDX: return (&cpu->r[RDX]);
	case VM_REG_GUEST_RBX: return (&cpu->r[RBX]);
	case VM_REG_GUEST_RSP: return (&cpu->r[RSP]);
	case VM_REG_GUEST_RBP: return (&cpu->r[RBP]);
	case VM_REG_GUEST_RSI: return (&cpu->r[RSI]);
	case VM_REG_GUEST_RDI: return (&cpu->r[RDI]);
	case VM_REG_GUEST_RFLAGS: return (&cpu->rflags);
	case VM_REG_GUEST_CR0: return (&env->cr0);
	case VM_REG_GUEST_RIP: other = (uint64_t)insn_hole; return (&other);
	default: break;
	}
	CHECK(name >= VM_REG_GUEST_R8 && name <= VM_REG_GUEST_R15);
	return (&cpu->r[8 + name - VM_REG_GUEST_R8]);
}

int vm_get_register(struct vm *vm, int c, enum vm_reg_name name, uint64_t *v) { (void)vm, (void)c; *v = *reg(name); return (0); }
int vm_set_register(struct vm *vm, int c, enum vm_reg_name name, uint64_t v) { (void)vm, (void)c; *reg(name) = v; return (0); }
int vm_get_seg_desc(struct vm *vm, int c, enum vm_reg_name name, struct seg_desc *d) { (void)vm, (void)c, (void)name; *d = env->seg; return (0); }
void vm_inject_fault(void *vm, int c, int vec, int has, int code) { (void)vm, (void)c, (void)vec, (void)has, (void)code; env->faults++; }
void vm_inject_pf(void *vm, int c, int code, uint64_t cr2) { (void)vm, (void)c, (void)code, (void)cr2; env->faults++; }
int vm_restart_instruction(void *vm, int c) { (void)vm, (void)c; restarted = true; return (0); }

void *
vm_gpa2hva(struct vm *vm, uint64_t gpa, uint64_t len)
{
	(void)vm;
	return (env->pt != NULL && gpa <= env->pt_size && len <= env->pt_size - gpa ? env->pt + gpa : NULL);
}

int
vm_copy_setup(struct vm *vm, int c, struct vm_guest_paging *paging, uint64_t gla, size_t len, int prot, struct vm_copyinfo *info,
    int n, int *fault)
{
	uint64_t gpa, off;

	(void)n;
	if (vm_gla2gpa(vm, c, paging, gla, prot, &gpa, fault) != 0)
		return (EFAULT);
	if (*fault)
		return (0);
	off = gpa - (uint64_t)insn_ram;
	if (off >= INSN_RAM || len > INSN_RAM - off)
		return (EFAULT);
	info->hva = cpu->ram + off;
	return (0);
}

void vm_copy_teardown(struct vm *vm, int c, struct vm_copyinfo *info, int n) { (void)vm, (void)c, (void)info, (void)n; }
void vm_copyin(struct vm *vm, int c, struct vm_copyinfo *info, void *p, size_t len) { (void)vm, (void)c; memcpy(p, info->hva, len); }
void vm_copyout(struct vm *vm, int c, const void *p, struct vm_copyinfo *info, size_t len) { (void)vm, (void)c; memcpy(info->hva, p, len); }

hv_return_t hv_vcpu_read_fpstate(hv_vcpuid_t c, void *p, size_t len) { (void)c, (void)len; memcpy(p, cpu->fx, 512); return (HV_SUCCESS); }
hv_return_t hv_vcpu_write_fpstate(hv_vcpuid_t c, const void *p, size_t len) { (void)c, (void)len; memcpy(cpu->fx, p, 512); return (HV_SUCCESS); }

static int
mmio_read(void *vm, int c, uint64_t gpa, uint64_t *v, int size, void *arg)
{
	uint64_t off = gpa - (uint64_t)insn_mmio;

	(void)vm, (void)c, (void)arg;
	*v = 0;
	if (off <= INSN_MMIO - (uint64_t)size)
		memcpy(v, cpu->mmio + off, (size_t)size);
	return (0);
}

static int
mmio_write(void *vm, int c, uint64_t gpa, uint64_t v, int size, void *arg)
{
	uint64_t off = gpa - (uint64_t)insn_mmio;

	(void)vm, (void)c, (void)arg;
	CHECK(size == 8 || v >> (8 * size) == 0);
	if (off <= INSN_MMIO - (uint64_t)size)
		memcpy(cpu->mmio + off, &v, (size_t)size);
	return (0);
}

bool
insn_emulate(struct insn_cpu *c, struct insn_env *e, const uint8_t *insn, int known, uint64_t gla, uint64_t gpa, bool *again)
{
	struct vie vie;

	cpu = c;
	env = e;
	restarted = false;
	vie_init(&vie, (const char *)insn, known);
	if (vmm_decode_instruction(NULL, 0, gla, e->paging.cpu_mode, e->seg.access >> 14 & 1, &vie) != 0)
		return (false);
	if (vmm_emulate_instruction(NULL, 0, gpa, &vie, &e->paging, mmio_read, mmio_write, NULL) != 0)
		return (false);
	*again = restarted;
	return (true);
}
