/*
 * The VMM's hypervisor calls (struct vmm_ops) for Intel guests on ARM processors: Hybrid Hypervisor translates the
 * guest's 64-bit code (engine_api.h), interp.c runs what it doesn't, and the devices are the VMM's own.
 *
 * The engine calls back for each access to a device, on the processor's own thread, and goes on when it's done. The
 * local APIC with its timer is the engine's: the VMM's one keeps only what it takes to find an interrupt's processor.
 *
 *   UVM_VMM_ENGINE_TALLY=FILE  the engine's own statistics
 *   UVM_VMM_ENGINE_TRACE=1     each instruction that the engine hands back
 *   UVM_VMM_ENGINE_WHERE=1     where each processor was when the VM ended, with its callers
 *   UVM_VMM_ENGINE_CENSUS=1    at the end: whose code was translated or came back in each second
 *   UVM_VMM_ENGINE_PROFILE=FILE  500 times a second for each processor: ms, processor, cr3, where it is and its callers
 *   UVM_VMM_ENGINE_SHARE=0     each process gets translations of its own, as if no other ran the same program
 *   UVM_VMM_ENGINE_KEPT=FILE   translations of an earlier start; made at this one's end if it isn't there
 */
#include <errno.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <engine_api.h>
#include <translator.h>
#include <compat_segments.h>
#include <Hypervisor/hv.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#ifndef __linux__
#include <mach-o/dyld.h>
#endif
#include <xhyve/support/apicreg.h>
#include <xhyve/support/misc.h>
#include <xhyve/support/specialreg.h>
#include <xhyve/vmm/vmm.h>
#include <xhyve/vmm/vmm_host.h>
#include <xhyve/vmm/vmm_ioport.h>
#include <xhyve/vmm/vmm_lapic.h>
#include <xhyve/vmm/x86.h>
#include <xhyve/vmm/io/vatpic.h>
#include <xhyve/vmm/io/vhpet.h>
#include <xhyve/vmm/io/vioapic.h>
#include <xhyve/vmm/io/vlapic.h>
#include <xhyve/vmm/io/vlapic_priv.h>
#include <xhyve/firmware/kcboot.h>
#include <xhyve/inout.h>
#include <xhyve/mem.h>
#include "cpu.h"
#include "engine.h"
#include "interp.h"

struct vcpu_engine {
	EngineHandle *handle;
	struct x86_state x;	/* the guest's registers, when CACHED */
	EngineX86State e;	/* the engine's, as last read: what X has no place for */
	bool cached, changed;
	bool calling_back;	/* the engine waits in one of the calls below */
	uint64_t nextrip;
	bool has_exit;		/* struct vm_exit is filled for the VMM */
	bool kicked, sample;
	uint32_t waiting[8], waiting_level[8];	/* vectors from before the engine's processor was there */
	uint64_t handed_back, runs, steps, last_unknown, asked_again, asked_again_steps;
};

struct apic_page {
	uint32_t reg[XHYVE_PAGE_SIZE / 4];
} __aligned(XHYVE_PAGE_SIZE);

extern int guest_ncpus;
bool uvm_other_msr(int vcpu, uint32_t code, bool write, uint64_t *val);

static struct vm *the_vm;
static struct vcpu_engine vcpus[VM_MAXCPU];
static struct apic_page apic_pages[VM_MAXCPU];
static uint64_t started_ns;
static bool trace, where;
static FILE *profile;
static struct early_map { uint64_t gpa; void *at; size_t size; } early[8];
static pthread_mutex_t post_lock = PTHREAD_MUTEX_INITIALIZER;

#ifdef __linux__
static uint64_t
host_ns(void)
{
	uint64_t t;

	__asm__ volatile("isb; mrs %0, cntvct_el0" : "=r"(t));
	return (t * 125 / 3);
}
#else
static uint64_t host_ns(void) { return (mach_absolute_time() * 125 / 3); }
#endif

/* The guest's TSC: nanoseconds since the VM's start; two for each in OS X 10.7, whose clock stands still at 1 GHz or less (its rtc_set_timescale). */
static uint64_t
guest_tsc(void *arg)
{
	(void)arg;
	return ((host_ns() - started_ns) << kcboot_clock_by_ratio);
}

/* Registers */

static void
from_engine(struct vcpu_engine *v)
{
	struct x86_state *x = &v->x;
	EngineX86State *e = &v->e;

	engine_get_state(v->handle, e);
	memcpy(x->gpr, e->gpr, sizeof(x->gpr));
	x->rip = e->rip, x->rflags = e->rflags;
	x->cr0 = e->cr0, x->cr2 = e->cr2, x->cr3 = e->cr3, x->cr4 = e->cr4, x->cr8 = e->cr8, x->efer = e->efer, x->xcr0 = e->xcr0;
	x->star = e->star, x->lstar = e->lstar, x->cstar = e->cstar, x->sfmask = e->sfmask;
	x->kernel_gs_base = e->kernel_gs_base, x->tsc_aux = e->tsc_aux;
	x->sysenter_cs = e->sysenter_cs, x->sysenter_esp = e->sysenter_esp, x->sysenter_eip = e->sysenter_eip;
	x->cpl = e->cpl, x->mxcsr = e->mxcsr;
	x->gdt = (struct x86_table){ e->gdt_base, e->gdt_limit };
	x->idt = (struct x86_table){ e->idt_base, e->idt_limit };
	for (int i = 0; i < X_SEGS; i++)
		x->seg[i] = (struct x86_seg){ .sel = e->sel[i], .limit = 0xffffffff, .access = 0xc093 | e->cpl << 5 };
	x->seg[X_CS].access = (e->compat ? 0xc09b : 0xa09b) | e->cpl << 5;
	x->seg[X_FS].base = e->fs_base, x->seg[X_GS].base = e->gs_base;
	x->ldt = (struct x86_seg){ .sel = e->ldtr, .base = e->ldt_base, .limit = e->ldt_limit, .access = 0x82 };
	x->tr = (struct x86_seg){ .sel = e->tr, .base = e->tss_base, .limit = e->tss_limit, .access = 0x8b };
	memcpy(x->xmm, e->xmm, sizeof(x->xmm));
	memcpy(x->ymm_hi, e->ymm_hi, sizeof(x->ymm_hi));
	memcpy(x->mm, e->mm, sizeof(x->mm));
	memcpy(x->fp_exp, e->fp_exp, sizeof(x->fp_exp));
	x->fcw = e->fcw, x->fsw = e->fsw, x->fop = e->fop, x->fcs = e->fcs, x->fds = e->fds;
	x->fp_top = e->fp_top, x->fp_tags = e->fp_tags, x->fip = e->fip, x->fdp = e->fdp;
	x->irq_shadow = e->irq_shadow;
	v->cached = true;
	v->changed = false;
}

static void
to_engine(struct vcpu_engine *v)
{
	struct x86_state *x = &v->x;
	EngineX86State *e = &v->e;

	memcpy(e->gpr, x->gpr, sizeof(x->gpr));
	e->rip = x->rip, e->rflags = x->rflags;
	e->cr0 = x->cr0, e->cr2 = x->cr2, e->cr3 = x->cr3, e->cr4 = x->cr4, e->cr8 = x->cr8, e->efer = x->efer, e->xcr0 = x->xcr0;
	e->star = x->star, e->lstar = x->lstar, e->cstar = x->cstar, e->sfmask = x->sfmask;
	e->kernel_gs_base = x->kernel_gs_base, e->tsc_aux = x->tsc_aux;
	e->sysenter_cs = x->sysenter_cs, e->sysenter_esp = x->sysenter_esp, e->sysenter_eip = x->sysenter_eip;
	e->cpl = x->cpl, e->mxcsr = x->mxcsr;
	e->gdt_base = x->gdt.base, e->gdt_limit = x->gdt.limit;
	e->idt_base = x->idt.base, e->idt_limit = x->idt.limit;
	e->seg_bad = 0;
	for (unsigned i = 0; i < X_SEGS; i++) {
		e->sel[i] = x->seg[i].sel;
		if (i != X_CS)
			e->seg_bad |= engine_compat_segment_bad(i, x->seg[i].sel, x->seg[i].access << 8, x->seg[i].base, x->seg[i].limit);
	}
	e->compat = !(x->seg[X_CS].access & X_SEG_L);
	e->fs_base = x->seg[X_FS].base, e->gs_base = x->seg[X_GS].base;
	e->ldtr = x->ldt.sel, e->ldt_base = x->ldt.base, e->ldt_limit = x->ldt.limit;
	e->tr = x->tr.sel, e->tss_base = x->tr.base, e->tss_limit = x->tr.limit;
	memcpy(e->xmm, x->xmm, sizeof(x->xmm));
	memcpy(e->ymm_hi, x->ymm_hi, sizeof(x->ymm_hi));
	memcpy(e->mm, x->mm, sizeof(x->mm));
	memcpy(e->fp_exp, x->fp_exp, sizeof(x->fp_exp));
	e->fcw = x->fcw, e->fsw = x->fsw, e->fop = x->fop, e->fcs = x->fcs, e->fds = x->fds;
	e->fp_top = x->fp_top, e->fp_tags = x->fp_tags, e->fip = x->fip, e->fdp = x->fdp;
	e->irq_shadow = x->irq_shadow;
	engine_set_state(v->handle, e);
	v->changed = false;
}

static struct x86_state *
state(int vcpuid)
{
	struct vcpu_engine *v = &vcpus[vcpuid];

	if (!v->cached)
		from_engine(v);
	return (&v->x);
}

/* Whether the engine can go on from here: it only knows long mode, and 32-bit code in it. */
static bool
engine_can(const struct x86_state *x)
{
	return ((x->efer & EFER_LMA) && (x->cr0 & 0x80000001) == 0x80000001 && ((x->seg[X_CS].access & (X_SEG_L | X_SEG_DB)) != 0));
}

/* Devices */

static void
device(int vcpuid, uint64_t gpa, bool write, unsigned size, uint64_t *val)
{
	int error;

	if (trace)
		fprintf(stderr, "engine: vCPU %d, %s %u bytes at %#llx, %#llx\n", vcpuid, write ? "write" : "read", size, (unsigned long long)gpa, (unsigned long long)*val);
	if (gpa >= VIOAPIC_BASE && gpa < VIOAPIC_BASE + VIOAPIC_SIZE)
		error = write ? vioapic_mmio_write(the_vm, vcpuid, gpa, *val, (int)size, NULL) :
		    vioapic_mmio_read(the_vm, vcpuid, gpa, val, (int)size, NULL);
	else if (gpa >= VHPET_BASE && gpa < VHPET_BASE + VHPET_SIZE)
		error = write ? vhpet_mmio_write(the_vm, vcpuid, gpa, *val, (int)size, NULL) :
		    vhpet_mmio_read(the_vm, vcpuid, gpa, val, (int)size, NULL);
	else if (gpa >= DEFAULT_APIC_BASE && gpa < DEFAULT_APIC_BASE + XHYVE_PAGE_SIZE)
		error = write ? lapic_mmio_write(the_vm, vcpuid, gpa, *val, (int)size, NULL) :
		    lapic_mmio_read(the_vm, vcpuid, gpa, val, (int)size, NULL);
	else
		error = access_mem(vcpuid, gpa, write, (int)size, val);
	if (error != 0 && !write)
		*val = ~0ull;
	if (error != 0 && trace)
		fprintf(stderr, "engine: vCPU %d, no device for the %s of %u bytes at %#llx\n", vcpuid,
		    write ? "write" : "read", size, (unsigned long long)gpa);
}

static uint32_t
port(int vcpuid, uint16_t number, bool in, unsigned size, uint32_t val)
{
	struct vm_exit exit = {
		.exitcode = VM_EXITCODE_INOUT,
		.u.inout = { .bytes = size & 7, .in = in, .port = number, .eax = val },
	};
	bool rest = false;

	if (trace)
		fprintf(stderr, "engine: vCPU %d, port %#x %s %u bytes, %#x\n", vcpuid, number, in ? "in" : "out", size, val);
	if (vm_handle_inout(the_vm, vcpuid, &exit, &rest) == 0 && !rest)
		return (exit.u.inout.eax);
	return (access_port(vcpuid, number, in, (int)size, &val) != 0 ? ~0u : val);
}

static bool
msr(int vcpuid, uint32_t number, bool write, uint64_t *val)
{
	uint64_t ratio = uvm_host_tsc_hz() / 100000000 & 0xff;
	bool retu = false;

	if (number == MSR_TSC) {
		if (!write)
			*val = guest_tsc(NULL);
		return (!write);
	}
	if (lapic_msr(number))
		return ((write ? lapic_wrmsr(the_vm, vcpuid, number, *val, &retu) : lapic_rdmsr(the_vm, vcpuid, number, val, &retu)) == 0);
	switch (number) {
	case MSR_MCG_CAP:
	case MSR_MCG_STATUS:
	case MSR_MTRRdefType:
	case MSR_MTRR4kBase ... MSR_MTRR4kBase + 8:
	case MSR_MTRR16kBase ... MSR_MTRR16kBase + 1:
	case MSR_MTRR64kBase:
	case MSR_BIOS_SIGN:
		if (!write)
			*val = 0;
		return (true);
	case MSR_PAT:
		if (!write)
			*val = 0x0007040600070406ull;
		return (true);
	case MSR_MTRRcap:
		if (!write)
			*val = 0;
		return (!write);
	case MSR_IA32_MISC_ENABLE:
		if (!write)
			*val = 1 | 1 << 11 | 1 << 12;
		return (true);
	case MSR_PLATFORM_INFO:
		if (!write)
			*val = kcboot_clock_by_ratio ? uvm_host_tsc_hz() / UVM_APIC_HZ << 8 : ratio << 8 | ratio << 40;
		return (!write);
	case MSR_TURBO_RATIO_LIMIT:
	case MSR_TURBO_RATIO_LIMIT1:
		if (!write)
			*val = ratio * 0x0101010101010101ull;
		return (!write);
	default:
		return (uvm_other_msr(vcpuid, number, write, val));
	}
}

/* The engine's calls */

#define CALL(v) struct vcpu_engine *v = arg; const int id = (int)(v - vcpus); v->calling_back = true
#define CALL_OVER(v) v->calling_back = false

static uint64_t
on_mmio_read(void *arg, uint64_t gpa, unsigned size)
{
	uint64_t val = 0;
	CALL(v);

	device(id, gpa, false, size, &val);
	CALL_OVER(v);
	return (val);
}

static void
on_mmio_write(void *arg, uint64_t gpa, unsigned size, uint64_t val)
{
	CALL(v);

	if (size < 8)
		val &= (1ull << size * 8) - 1;
	device(id, gpa, true, size, &val);
	CALL_OVER(v);
}

static uint32_t
on_port_read(void *arg, uint16_t number, unsigned size)
{
	uint32_t val;
	CALL(v);

	val = port(id, number, true, size, 0);
	CALL_OVER(v);
	return (val);
}

static void
on_port_write(void *arg, uint16_t number, unsigned size, uint32_t val)
{
	CALL(v);

	port(id, number, false, size, size < 4 ? val & ((1u << size * 8) - 1) : val);
	CALL_OVER(v);
}

static bool
on_read_msr(void *arg, uint32_t number, uint64_t *val)
{
	bool known;
	CALL(v);

	known = msr(id, number, false, val);
	CALL_OVER(v);
	return (known);
}

static bool
on_write_msr(void *arg, uint32_t number, uint64_t val)
{
	bool known;
	CALL(v);

	known = msr(id, number, true, &val);
	CALL_OVER(v);
	return (known);
}

static void
on_cpuid_ex(void *arg, uint32_t leaf, uint32_t sub, uint64_t args, uint64_t cr3, uint64_t cr0, uint64_t cr4, uint64_t efer,
    uint64_t xcr0, uint32_t cpl, uint32_t out[4])
{
	CALL(v);

	(void)args, (void)cr3, (void)cr0, (void)efer, (void)xcr0, (void)cpl;
	v->x.cr4 = cr4;
	out[0] = leaf, out[1] = 0, out[2] = sub, out[3] = 0;
	x86_emulate_cpuid(the_vm, id, &out[0], &out[1], &out[2], &out[3]);
	CALL_OVER(v);
}

static void
on_cpuid(void *arg, uint32_t leaf, uint32_t sub, uint32_t out[4])
{
	on_cpuid_ex(arg, leaf, sub, 0, 0, 0, vcpus[(struct vcpu_engine *)arg - vcpus].x.cr4, 0, 0, 0, out);
}

/* The 8259's interrupts, which the kernel only uses until it has set up the APICs. */
static int
on_acknowledge(void *arg)
{
	const int id = (int)((struct vcpu_engine *)arg - vcpus);
	int vector;

	if (!vm_extint_pending(the_vm, id))
		return (-1);
	vatpic_pending_intr(the_vm, &vector);
	vm_extint_clear(the_vm, id);
	vatpic_intr_accepted(the_vm, vector);
	return (vector);
}

static bool
on_waiting(void *arg)
{
	return (vm_extint_pending(the_vm, (int)((struct vcpu_engine *)arg - vcpus)));
}

static bool
on_wait(void *arg, uint64_t deadline)
{
	(void)arg, (void)deadline;
	return (true);
}

static void
on_eoi(void *arg, uint8_t vector)
{
	CALL(v);

	vioapic_process_eoi(the_vm, id, vector);
	CALL_OVER(v);
}

/* An interrupt for another processor that the engine doesn't have yet, or one that starts it. */
static void
on_icr(void *arg, uint64_t icr)
{
	struct vlapic *vlapic;
	bool retu = false;
	CALL(v);

	vlapic = vm_lapic(the_vm, id);
	vlapic->apic_page->icr_hi = icr >> 32;
	vlapic->apic_page->icr_lo = (uint32_t)icr;
	vlapic_icrlo_write_handler(vlapic, &retu);
	if (retu) {
		v->has_exit = true;
		engine_request_boundary(v->handle);
	}
	CALL_OVER(v);
}

static const EngineMachineOps machine = {
	.mmio_read = on_mmio_read, .mmio_write = on_mmio_write, .port_read = on_port_read, .port_write = on_port_write,
	.read_msr = on_read_msr, .write_msr = on_write_msr, .cpuid = on_cpuid, .cpuid_ex = on_cpuid_ex,
	.acknowledge_interrupt = on_acknowledge, .has_interrupt_waiting = on_waiting, .wait_for_interrupt = on_wait,
	.apic_eoi = on_eoi, .apic_icr = on_icr,
};

/* The interpreter's */

static void *
i_memory(void *arg, uint64_t gpa, uint32_t len)
{
	(void)arg;
	return (vm_gpa2hva(the_vm, gpa, len));
}

static void
i_written(void *arg, uint64_t gpa, uint32_t len)
{
	uvm_guest_written(gpa, len);
	(void)arg;
}

static void
i_device(void *arg, uint64_t gpa, bool write, uint32_t len, uint64_t *val)
{
	CALL(v);

	device(id, gpa, write, len, val);
	CALL_OVER(v);
}

static void
i_port(void *arg, uint16_t number, bool write, uint32_t len, uint32_t *val)
{
	CALL(v);

	*val = port(id, number, !write, len, *val);
	CALL_OVER(v);
}

static bool
i_msr(void *arg, uint32_t number, bool write, uint64_t *val)
{
	bool known;
	CALL(v);

	known = msr(id, number, write, val);
	CALL_OVER(v);
	return (known);
}

static void
interpret(int vcpuid, struct vm_exit *vme, int vector, bool has_error, uint32_t error)
{
	struct vcpu_engine *v = &vcpus[vcpuid];
	const struct x86_env env = {
		.arg = v, .memory = i_memory, .written = i_written, .device = i_device, .port = i_port, .msr = i_msr,
		.cpuid = on_cpuid, .tsc = guest_tsc,
	};
	struct x86_state *x = state(vcpuid);
	enum x86_result r;
	uint8_t code[8] = { 0 };
	uint64_t gpa, rip = x->rip;
	void *at;

	v->changed = true;
	v->steps++;
	r = vector >= 0 ? x86_deliver(x, &env, vector, has_error, error, false) : x86_step(x, &env);
	if (r == X86_UNKNOWN && vector < 0) {
		/* The engine also hands back an instruction whose second page another processor has mapped just now, taking it for one outside RAM. */
		if ((rip & 0xfff) > 0x1000 - 15 && (v->asked_again != rip || v->steps > v->asked_again_steps + 1)) {
			v->asked_again = rip;
			v->asked_again_steps = v->steps;
			return;
		}
		for (int i = 0; i < 8; i++)
			if (x86_translate(x, &env, x->rip + x->seg[X_CS].base + (uint64_t)i, &gpa) && (at = vm_gpa2hva(the_vm, gpa, 1)) != NULL)
				code[i] = *(uint8_t *)at;
		if (v->last_unknown != rip)
			fprintf(stderr, "engine: vCPU %d, unknown instruction at %#llx: %02x %02x %02x %02x %02x %02x %02x %02x\n", vcpuid,
			    (unsigned long long)rip, code[0], code[1], code[2], code[3], code[4], code[5], code[6], code[7]);
		v->last_unknown = rip;
		r = x86_deliver(x, &env, IDT_UD, false, 0, false);
	}
	if (r == X86_HLT) {
		vme->exitcode = VM_EXITCODE_HLT;
		vme->u.hlt.rflags = x->rflags;
		v->has_exit = true;
	} else if (r != X86_OK) {
		fprintf(stderr, "engine: vCPU %d, triple fault at %#llx\n", vcpuid, (unsigned long long)rip);
		vm_vcpu_dump(the_vm, vcpuid);
		vm_suspend(the_vm, VM_SUSPEND_TRIPLEFAULT);
	}
}

/* struct vmm_ops */

static void *sampler(void *arg);

static int
engine_init(void)
{
	trace = getenv("UVM_VMM_ENGINE_TRACE") != NULL;
	where = getenv("UVM_VMM_ENGINE_WHERE") != NULL;
	return (0);
}

static int engine_cleanup(void) { return (0); }

static void *
engine_vm_init(struct vm *vm)
{
	the_vm = vm;
	memset(apic_pages, 0, sizeof(apic_pages));
	started_ns = host_ns();
	if (getenv("UVM_VMM_ENGINE_PROFILE") != NULL && (profile = fopen(getenv("UVM_VMM_ENGINE_PROFILE"), "w")) != NULL) {
		pthread_t thread;
		pthread_create(&thread, NULL, sampler, NULL);
	}
	return (vm);
}

static void engine_vm_cleanup(void *arg) { (void)arg; }

static int
engine_vcpu_init(void *arg, int vcpuid)
{
	struct vcpu_engine *v = &vcpus[vcpuid];
	struct x86_state *x = &v->x;

	(void)arg;
	*x = (struct x86_state){ .rflags = 2, .cr0 = 0x10, .xcr0 = 1, .mxcsr = 0x1f80, .fcw = 0x37f };
	for (int i = 0; i < X_SEGS; i++)
		x->seg[i] = (struct x86_seg){ .limit = 0xffff, .access = i == X_CS ? 0x9b : 0x93 };
	x->ldt = (struct x86_seg){ .limit = 0xffff, .access = 0x82 };
	x->tr = (struct x86_seg){ .limit = 0xffff, .access = 0x8b };
	v->cached = v->changed = true;
	v->nextrip = ~0ull;
	return (0);
}

static void engine_vcpu_cleanup(void *arg, int vcpuid) { (void)arg, (void)vcpuid; }

static const char *kept;
static bool keep;

static void
at_exit(void)
{
	TrStats t = tr_stats();

	unsigned long long file = t.kept_asked + t.kept_neighbours;

	if (getenv("UVM_VMM_ENGINE_CENSUS") != NULL)
		tr_census();
	keep |= kept != NULL && file == 0; /* the file was of another system, or not to be used */
	if (kept != NULL && !keep)
		tr_models_save(kept);
	fprintf(stderr, "engine: %llu blocks translated, %llu came back at %llu places, %llu within this start%s, %llu from shared pages\n", (unsigned long long)t.blocks,
	    file, (unsigned long long)t.kept_asked, (unsigned long long)t.reused - file,
	    !keep ? "" : tr_kept_save(kept) ? "; kept" : "; not kept", (unsigned long long)(t.pages_found + t.pages_filled));
}

/* The engine's processor, on the thread that runs it. */
static void
create(int vcpuid)
{
	struct vcpu_engine *v = &vcpus[vcpuid];
	EngineMachineOps ops = machine;
	EngineHandle *handle;
	EngineApicState apic = {
		.apic_base = DEFAULT_APIC_BASE, .enabled = 1,
		.id = (uint32_t)vcpuid << 24, .id_x2 = (uint32_t)vcpuid, .dfr = 0xffffffff, .svr = 0xff, .lvt_timer = APIC_LVT_M,
		.lvt = { APIC_LVT_M, APIC_LVT_M, APIC_LVT_M, APIC_LVT_M, APIC_LVT_M },
	};
	enum x2apic_state x2apic;
	const char *tally;

	ops.opaque = v;
	if (vcpuid == 0) {
		EngineConfig config = {
			.ram_bytes = uvm_engine_low + uvm_engine_high, .ram_host = uvm_engine_ram,
			.ram_below_4g = uvm_engine_high != 0 ? uvm_engine_low : 0,
			.kernel_model = true, .precise_flags = true, .tso = true, .tzcnt_lzcnt = uvm_cpu_avx(), .hybrid = true,
		};
		handle = engine_create(&config, &ops);
		if (handle != NULL)
			engine_prepare_count(handle, (uint32_t)guest_ncpus);
		if ((kept = getenv("UVM_VMM_ENGINE_KEPT")) != NULL) {
			keep = access(kept, F_OK) != 0;
			tr_kept(kept);
		}
		if (kept != NULL || getenv("UVM_VMM_ENGINE_WHERE") != NULL)
			atexit(at_exit);
		for (size_t i = 0; handle != NULL && i < nitems(early); i++)
			if (early[i].size != 0 && !engine_map_direct(handle, early[i].gpa, early[i].at, early[i].size))
				fprintf(stderr, "engine: no direct access to %#llx\n", (unsigned long long)early[i].gpa);
	} else {
		handle = engine_create_secondary(vcpus[0].handle, (uint32_t)vcpuid, &ops);
	}
	if (handle == NULL)
		xhyve_abort("the engine can't make processor %d\n", vcpuid);
	engine_get_state(handle, &v->e);
	engine_set_tsc(handle, -started_ns, 0, kcboot_clock_by_ratio, 1);
	if (vm_get_x2apic_state(the_vm, vcpuid, &x2apic) == 0 && x2apic == X2APIC_ENABLED)
		apic.x2apic = 1, vm_lapic(the_vm, vcpuid)->apic_page->svr |= APIC_SVR_ENABLE;
	engine_apic_sync_from_host(handle, &apic);
	if (vcpuid == 0 && (tally = getenv("UVM_VMM_ENGINE_TALLY")) != NULL)
		engine_tally_start(handle, tally);
	pthread_mutex_lock(&post_lock);
	for (int i = 0; i < 256; i++)
		if (v->waiting[i / 32] >> i % 32 & 1)
			engine_post_vector(handle, (uint8_t)i, v->waiting_level[i / 32] >> i % 32 & 1);
	__atomic_store_n(&v->handle, handle, __ATOMIC_SEQ_CST);
	pthread_mutex_unlock(&post_lock);
}

static uint64_t *
reg_ptr(struct x86_state *x, enum vm_reg_name reg)
{
	switch (reg) {
	case VM_REG_GUEST_RAX: return (&x->gpr[X_RAX]);
	case VM_REG_GUEST_RBX: return (&x->gpr[X_RBX]);
	case VM_REG_GUEST_RCX: return (&x->gpr[X_RCX]);
	case VM_REG_GUEST_RDX: return (&x->gpr[X_RDX]);
	case VM_REG_GUEST_RSI: return (&x->gpr[X_RSI]);
	case VM_REG_GUEST_RDI: return (&x->gpr[X_RDI]);
	case VM_REG_GUEST_RBP: return (&x->gpr[X_RBP]);
	case VM_REG_GUEST_RSP: return (&x->gpr[X_RSP]);
	case VM_REG_GUEST_R8: return (&x->gpr[8]);
	case VM_REG_GUEST_R9: return (&x->gpr[9]);
	case VM_REG_GUEST_R10: return (&x->gpr[10]);
	case VM_REG_GUEST_R11: return (&x->gpr[11]);
	case VM_REG_GUEST_R12: return (&x->gpr[12]);
	case VM_REG_GUEST_R13: return (&x->gpr[13]);
	case VM_REG_GUEST_R14: return (&x->gpr[14]);
	case VM_REG_GUEST_R15: return (&x->gpr[15]);
	case VM_REG_GUEST_RIP: return (&x->rip);
	case VM_REG_GUEST_RFLAGS: return (&x->rflags);
	case VM_REG_GUEST_CR0: return (&x->cr0);
	case VM_REG_GUEST_CR2: return (&x->cr2);
	case VM_REG_GUEST_CR3: return (&x->cr3);
	case VM_REG_GUEST_CR4: return (&x->cr4);
	case VM_REG_GUEST_EFER: return (&x->efer);
	default: return (NULL);
	}
}

static struct x86_seg *
seg_ptr(struct x86_state *x, enum vm_reg_name reg)
{
	switch (reg) {
	case VM_REG_GUEST_ES: return (&x->seg[X_ES]);
	case VM_REG_GUEST_CS: return (&x->seg[X_CS]);
	case VM_REG_GUEST_SS: return (&x->seg[X_SS]);
	case VM_REG_GUEST_DS: return (&x->seg[X_DS]);
	case VM_REG_GUEST_FS: return (&x->seg[X_FS]);
	case VM_REG_GUEST_GS: return (&x->seg[X_GS]);
	case VM_REG_GUEST_LDTR: return (&x->ldt);
	case VM_REG_GUEST_TR: return (&x->tr);
	default: return (NULL);
	}
}

static int
engine_getreg(void *arg, int vcpuid, enum vm_reg_name reg, uint64_t *val)
{
	struct vcpu_engine *v = &vcpus[vcpuid];
	struct x86_state *x = v->calling_back ? &v->x : state(vcpuid);

	(void)arg;
	if (reg_ptr(x, reg) != NULL)
		*val = *reg_ptr(x, reg);
	else if (seg_ptr(x, reg) != NULL)
		*val = seg_ptr(x, reg)->sel;
	else if (reg == VM_REG_GUEST_INTR_SHADOW)
		*val = x->irq_shadow;
	else if (reg == VM_REG_GUEST_DR7)
		*val = 0x400;
	else
		return (EINVAL);
	return (0);
}

static int
engine_setreg(void *arg, int vcpuid, enum vm_reg_name reg, uint64_t val)
{
	struct vcpu_engine *v = &vcpus[vcpuid];
	struct x86_state *x;

	(void)arg;
	/* A device's answer to a port read, which the engine or the interpreter puts into the register itself. */
	if (v->calling_back)
		return (reg == VM_REG_GUEST_RAX ? 0 : EINVAL);
	x = state(vcpuid);
	v->changed = true;
	if (reg_ptr(x, reg) != NULL)
		*reg_ptr(x, reg) = val;
	else if (seg_ptr(x, reg) != NULL)
		seg_ptr(x, reg)->sel = (uint16_t)val;
	else if (reg == VM_REG_GUEST_INTR_SHADOW)
		x->irq_shadow = val != 0;
	else if (reg != VM_REG_GUEST_DR7)
		return (EINVAL);
	return (0);
}

static int
engine_getdesc(void *arg, int vcpuid, enum vm_reg_name reg, struct seg_desc *desc)
{
	struct x86_state *x = state(vcpuid);
	struct x86_seg *g = seg_ptr(x, reg);

	(void)arg;
	if (reg == VM_REG_GUEST_GDTR || reg == VM_REG_GUEST_IDTR)
		*desc = (struct seg_desc){ .base = reg == VM_REG_GUEST_GDTR ? x->gdt.base : x->idt.base,
		    .limit = reg == VM_REG_GUEST_GDTR ? x->gdt.limit : x->idt.limit };
	else if (g != NULL)
		*desc = (struct seg_desc){ .base = g->base, .limit = g->limit, .access = g->access };
	else
		return (EINVAL);
	return (0);
}

static int
engine_setdesc(void *arg, int vcpuid, enum vm_reg_name reg, struct seg_desc *desc)
{
	struct x86_state *x = state(vcpuid);
	struct x86_seg *g = seg_ptr(x, reg);

	(void)arg;
	vcpus[vcpuid].changed = true;
	if (reg == VM_REG_GUEST_GDTR || reg == VM_REG_GUEST_IDTR)
		*(reg == VM_REG_GUEST_GDTR ? &x->gdt : &x->idt) = (struct x86_table){ desc->base, desc->limit };
	else if (g != NULL)
		g->base = desc->base, g->limit = desc->limit, g->access = desc->access;
	else
		return (EINVAL);
	return (0);
}

static int
engine_getcap(void *arg, int vcpu, enum vm_cap_type type, int *val)
{
	(void)arg, (void)vcpu, (void)type;
	*val = 0;
	return (0);
}

static int
engine_setcap(void *arg, int vcpu, enum vm_cap_type type, int val)
{
	(void)arg, (void)vcpu, (void)type, (void)val;
	return (0);
}

static void
engine_vcpu_dump(void *arg, int vcpuid)
{
	static const char *segs[] = { "es", "cs", "ss", "ds", "fs", "gs" };
	struct x86_state *x = state(vcpuid);

	(void)arg;
	fprintf(stderr, "rip %#llx rflags %#llx cpl %u\n", (unsigned long long)x->rip, (unsigned long long)x->rflags, x->cpl);
	for (int i = 0; i < 16; i++)
		fprintf(stderr, "r%d %#llx%c", i, (unsigned long long)x->gpr[i], i % 4 == 3 ? '\n' : ' ');
	fprintf(stderr, "cr0 %#llx cr2 %#llx cr3 %#llx cr4 %#llx efer %#llx gdt %#llx/%#x idt %#llx/%#x\n",
	    (unsigned long long)x->cr0, (unsigned long long)x->cr2, (unsigned long long)x->cr3, (unsigned long long)x->cr4,
	    (unsigned long long)x->efer, (unsigned long long)x->gdt.base, x->gdt.limit, (unsigned long long)x->idt.base, x->idt.limit);
	for (int i = 0; i < X_SEGS; i++)
		fprintf(stderr, "%s %#x base %#llx limit %#x access %#x\n", segs[i], x->seg[i].sel,
		    (unsigned long long)x->seg[i].base, x->seg[i].limit, x->seg[i].access);
}

int uvm_vmx_getreg(int vcpu, enum vm_reg_name reg, uint64_t *val) { return (engine_getreg(NULL, vcpu, reg, val)); }
int uvm_vmx_getdesc(int vcpu, enum vm_reg_name reg, struct seg_desc *desc) { return (engine_getdesc(NULL, vcpu, reg, desc)); }

void uvm_apic_report(uint64_t guest_cnt);
int uvm_asked(int i, uint64_t asked[4], uint64_t *cr3);

static bool
guest_word(struct x86_state *x, uint64_t at, uint64_t *v)
{
	const struct x86_env env = { .memory = i_memory };
	uint64_t gpa;
	void *host;

	if ((at & 7) || !x86_translate(x, &env, at, &gpa) || (host = vm_gpa2hva(the_vm, gpa, 8)) == NULL)
		return (false);
	memcpy(v, host, 8);
	return (true);
}

/* Where the threads of this program are, as addresses that its symbols know. */
static void
say_threads(void)
{
#ifndef __linux__
	const uint64_t slide = (uint64_t)_dyld_get_image_vmaddr_slide(0);
	thread_act_array_t threads;
	mach_msg_type_number_t count;

	if (task_threads(mach_task_self(), &threads, &count) != KERN_SUCCESS)
		return;
	for (mach_msg_type_number_t i = 0; i < count; i++) {
		arm_thread_state64_t t;
		mach_msg_type_number_t n = ARM_THREAD_STATE64_COUNT;
		char line[1400];
		int at;

		if (threads[i] != mach_thread_self() && thread_get_state(threads[i], ARM_THREAD_STATE64, (thread_state_t)&t, &n) == KERN_SUCCESS) {
			uint64_t frame = arm_thread_state64_get_fp(t), next[2];
			vm_size_t got;

			at = snprintf(line, sizeof(line), "uvm-vmm: thread %u at %#llx %#llx", i, (unsigned long long)(arm_thread_state64_get_pc(t) - slide),
			    (unsigned long long)((arm_thread_state64_get_lr(t) & 0x7fffffffffull) - slide));
			for (int j = 0; j < 14 && frame != 0 && vm_read_overwrite(mach_task_self(), frame, sizeof(next), (vm_address_t)next, &got) == KERN_SUCCESS; j++, frame = next[0])
				at += snprintf(line + at, sizeof(line) - (size_t)at, " %#llx", (unsigned long long)((next[1] & 0x7fffffffffull) - slide));
			at += snprintf(line + at, sizeof(line) - (size_t)at, "; x");
			for (int j = 0; j < 29; j++)
				at += snprintf(line + at, sizeof(line) - (size_t)at, " %llx", (unsigned long long)t.__x[j]);
			fprintf(stderr, "%s\n", line);
		}
		mach_port_deallocate(mach_task_self(), threads[i]);
	}
	vm_deallocate(mach_task_self(), (vm_address_t)threads, count * sizeof(*threads));
#endif
}

/* What each vCPU last asked the engine's host side for, and the guest's bytes there if it was a translation. */
static void
say_asked(void)
{
	for (int i = 0; i < VM_MAXCPU; i++) {
		struct x86_state x = vcpus[0].x;
		uint64_t asked[4], word;

		if (!uvm_asked(i, asked, &x.cr3))
			continue;
		x.cpl = 0;
		fprintf(stderr, "uvm-vmm: vcpu%d asked %#llx %#llx %#llx %#llx, bytes from %#llx:", i, (unsigned long long)asked[0], (unsigned long long)asked[1],
		    (unsigned long long)asked[2], (unsigned long long)asked[3], (unsigned long long)asked[1] & ~7ull);
		for (uint64_t at = asked[1] & ~7ull; at < (asked[1] & ~7ull) + 512 && guest_word(&x, at, &word); at += 8)
			fprintf(stderr, " %016llx", (unsigned long long)__builtin_bswap64(word));
		fputc('\n', stderr);
	}
}

void uvm_dump_vcpus(void);
void
uvm_dump_vcpus(void)
{
	char text[4096];

	for (int i = 0; i < VM_MAXCPU; i++) {
		struct vcpu_engine *v = &vcpus[i];

		if (v->nextrip == 0)
			continue;
		fprintf(stderr, "uvm-vmm: vcpu%d engine runs %llu, handed back %llu, interpreted %llu, last rip %#llx cs %#x access %#x\n", i,
		    (unsigned long long)v->runs, (unsigned long long)v->handed_back, (unsigned long long)v->steps,
		    (unsigned long long)v->x.rip, v->x.seg[X_CS].sel, v->x.seg[X_CS].access);
		if (v->handle != NULL) {
			engine_debug_text(v->handle, text, sizeof(text));
			fputs(text, stderr);
		}
	}
	uvm_apic_report(0);
	say_asked();
	say_threads();
	if (vcpus[0].handle != NULL)
		engine_tally_write(vcpus[0].handle);
}

static void
say_where(int vcpuid)
{
	struct x86_state x = *state(vcpuid);
	uint64_t frame = x.gpr[X_RBP], next, caller;
	char line[640];
	int n = snprintf(line, sizeof(line), "engine: vCPU %d was at %#llx, flags %#llx, cr3 %#llx, from", vcpuid, (unsigned long long)x.rip,
	    (unsigned long long)x.rflags, (unsigned long long)x.cr3);

	x.cpl = 0;
	for (int i = 0; i < 24 && guest_word(&x, frame, &next) && guest_word(&x, frame + 8, &caller); i++, frame = next) {
		n += snprintf(line + n, sizeof(line) - (size_t)n, " %#llx", (unsigned long long)caller);
		if (next <= frame)
			break;
	}
	fprintf(stderr, "%s\n", line);
}

static void
sample(int vcpuid)
{
	struct x86_state x = *state(vcpuid);
	uint64_t frame = x.gpr[X_RBP], next, caller;
	char line[200];
	int n = snprintf(line, sizeof(line), "%llu %d %llx %llx", (unsigned long long)((host_ns() - started_ns) / 1000000), vcpuid, (unsigned long long)x.cr3,
	    (unsigned long long)x.rip);

	x.cpl = 0;
	for (int i = 0; i < 6 && guest_word(&x, frame, &next) && guest_word(&x, frame + 8, &caller); i++, frame = next) {
		n += snprintf(line + n, sizeof(line) - (size_t)n, " %llx", (unsigned long long)caller);
		if (next <= frame)
			break;
	}
	fprintf(profile, "%s\n", line);
}

static void *
sampler(void *arg)
{
	(void)arg;
	for (;;) {
		usleep(2000);
		for (int i = 0; i < guest_ncpus; i++) {
			EngineHandle *handle = __atomic_load_n(&vcpus[i].handle, __ATOMIC_SEQ_CST);
			if (handle == NULL)
				continue;
			__atomic_store_n(&vcpus[i].sample, true, __ATOMIC_SEQ_CST);
			__atomic_store_n(&vcpus[i].kicked, true, __ATOMIC_SEQ_CST);
			engine_request_boundary(handle);
		}
	}
	return (NULL);
}

static int
engine_run_vcpu(void *arg, int vcpuid, register_t rip, void *rendezvous, void *suspend)
{
	struct vcpu_engine *v = &vcpus[vcpuid];
	struct vm_exit *vme = vm_exitinfo(the_vm, vcpuid);
	EngineRunResult r;
	uint64_t info;

	(void)arg;
	if ((uint64_t)rip != v->nextrip)
		state(vcpuid)->rip = (uint64_t)rip, v->changed = true;
	while (!v->has_exit) {
		__atomic_store_n(&v->kicked, false, __ATOMIC_SEQ_CST);
		if (vcpu_suspended(suspend)) {
			if (where)
				say_where(vcpuid);
			vm_exit_suspended(the_vm, vcpuid, state(vcpuid)->rip);
			break;
		}
		if (vcpu_rendezvous_pending(rendezvous)) {
			vm_exit_rendezvous(the_vm, vcpuid, state(vcpuid)->rip);
			break;
		}
		if (vm_entry_intinfo(the_vm, vcpuid, &info)) {
			interpret(vcpuid, vme, (uint8_t)info, (info & VM_INTINFO_DEL_ERRCODE) != 0, (uint32_t)(info >> 32));
			continue;
		}
		if (vm_nmi_pending(the_vm, vcpuid)) {
			vm_nmi_clear(the_vm, vcpuid);
			interpret(vcpuid, vme, IDT_NMI, false, 0);
			continue;
		}
		if (v->cached && !engine_can(&v->x)) {
			interpret(vcpuid, vme, -1, false, 0);
			continue;
		}
		if (v->handle == NULL)
			create(vcpuid);
		if (v->changed)
			to_engine(v);
		if (vm_extint_pending(the_vm, vcpuid)) {
			engine_set_irq_line(v->handle, true);
			engine_kick(v->handle);
		}
		if (__atomic_load_n(&v->kicked, __ATOMIC_SEQ_CST))
			continue;
		v->runs++;
		v->cached = false;
		r = engine_run(v->handle);
		if (profile != NULL && __atomic_exchange_n(&v->sample, false, __ATOMIC_SEQ_CST))
			sample(vcpuid);
		if (r == ENGINE_RUN_FALLBACK) {
			v->handed_back++;
			if (trace)
				fprintf(stderr, "engine: vCPU %d hands back %#llx\n", vcpuid, (unsigned long long)state(vcpuid)->rip);
			interpret(vcpuid, vme, -1, false, 0);
		} else if (r == ENGINE_RUN_ERROR || r == ENGINE_RUN_HALTED) {
			fprintf(stderr, "engine: vCPU %d stopped: %s\n", vcpuid, r == ENGINE_RUN_ERROR ? engine_error_text(v->handle) : "halted");
			engine_vcpu_dump(NULL, vcpuid);
			vm_suspend(the_vm, VM_SUSPEND_TRIPLEFAULT);
		}
	}
	if (v->has_exit)
		vme->rip = state(vcpuid)->rip, vme->inst_length = 0;
	v->has_exit = false;
	v->nextrip = vme->rip;
	return (0);
}

/* Any thread: the processor has to look at what vmm.c has for it. */
static void
engine_vcpu_interrupt(int vcpuid)
{
	struct vcpu_engine *v = &vcpus[vcpuid];
	EngineHandle *handle = __atomic_load_n(&v->handle, __ATOMIC_SEQ_CST);

	__atomic_store_n(&v->kicked, true, __ATOMIC_SEQ_CST);
	if (handle != NULL)
		engine_request_boundary(handle);
}

static int
set_intr_ready(struct vlapic *vlapic, int vector, bool level)
{
	struct vcpu_engine *v = &vcpus[vlapic->vcpuid];
	EngineHandle *handle = __atomic_load_n(&v->handle, __ATOMIC_ACQUIRE);

	if (handle == NULL) {
		pthread_mutex_lock(&post_lock);
		if ((handle = v->handle) == NULL) {
			v->waiting[vector / 32] |= 1u << vector % 32;
			if (level)
				v->waiting_level[vector / 32] |= 1u << vector % 32;
		}
		pthread_mutex_unlock(&post_lock);
	}
	if (handle != NULL)
		engine_post_vector(handle, (uint8_t)vector, level);
	return (0);
}

static struct vlapic *
engine_vlapic_init(void *arg, int vcpuid)
{
	struct vlapic *vlapic = calloc(1, sizeof(*vlapic));

	(void)arg;
	vlapic->vm = the_vm;
	vlapic->vcpuid = vcpuid;
	vlapic->apic_page = (struct LAPIC *)&apic_pages[vcpuid];
	vlapic->ops.set_intr_ready = set_intr_ready;
	vlapic_init(vlapic);
	return (vlapic);
}

static void
engine_vlapic_cleanup(void *arg, struct vlapic *vlapic)
{
	(void)arg;
	vlapic_cleanup(vlapic);
	free(vlapic);
}

/* vmm.c knows its hypervisor by this name. */
struct vmm_ops vmm_ops_intel = {
	.init = engine_init,
	.cleanup = engine_cleanup,
	.vm_init = engine_vm_init,
	.vcpu_init = engine_vcpu_init,
	.vcpu_dump = engine_vcpu_dump,
	.vmrun = engine_run_vcpu,
	.vm_cleanup = engine_vm_cleanup,
	.vcpu_cleanup = engine_vcpu_cleanup,
	.vmgetreg = engine_getreg,
	.vmsetreg = engine_setreg,
	.vmgetdesc = engine_getdesc,
	.vmsetdesc = engine_setdesc,
	.vmgetcap = engine_getcap,
	.vmsetcap = engine_setcap,
	.vlapic_init = engine_vlapic_init,
	.vlapic_cleanup = engine_vlapic_cleanup,
	.vcpu_interrupt = engine_vcpu_interrupt,
};

/* For the devices */

/* A device has written to the guest's memory: code translated from there and page tables shadowed from there are out of date. */
void
uvm_guest_written(uint64_t gpa, uint64_t len)
{
	EngineHandle *handle = __atomic_load_n(&vcpus[0].handle, __ATOMIC_ACQUIRE);

	if (handle != NULL && len != 0)
		engine_note_write(handle, gpa, len);
}

/* The same, where the device only knows the host's address; AT may lie outside of the guest's memory. */
void
uvm_host_written(const void *at, uint64_t len)
{
	uint64_t offset = (uint64_t)((uintptr_t)at - (uintptr_t)uvm_engine_ram);

	if (offset < uvm_engine_low)
		uvm_guest_written(offset, len);
	else if (offset < uvm_engine_low + uvm_engine_high)
		uvm_guest_written(offset - uvm_engine_low + (1ull << 32), len);
}

/* A device's memory that the guest reaches without its help, such as a screen. The engine gets it when it's there. */
hv_return_t
hv_vm_map(const void *uva, uint64_t gpa, size_t size, unsigned flags)
{
	EngineHandle *handle = vcpus[0].handle;

	if ((flags & HV_MEMORY_WRITE) == 0)
		return (-1);
	if (handle != NULL)
		return (engine_map_direct(handle, gpa, (void *)(uintptr_t)uva, size) ? 0 : -1);
	for (size_t i = 0; i < nitems(early); i++)
		if (early[i].size == 0) {
			early[i] = (struct early_map){ gpa, (void *)(uintptr_t)uva, size };
			return (0);
		}
	return (-1);
}

hv_return_t
hv_vm_unmap(uint64_t gpa, size_t size)
{
	if (vcpus[0].handle == NULL) {
		for (size_t i = 0; i < nitems(early); i++)
			if (early[i].gpa == gpa)
				early[i].size = 0;
		return (0);
	}
	engine_unmap_direct(vcpus[0].handle, gpa, size);
	return (0);
}

/* Only the XMM registers of the FXSAVE layout: what the callers want. */
hv_return_t
hv_vcpu_read_fpstate(hv_vcpuid_t vcpu, void *buf, size_t size)
{
	memset(buf, 0, size);
	if (size >= 416)
		memcpy((char *)buf + 160, state((int)vcpu)->xmm, 256);
	return (0);
}

hv_return_t
hv_vcpu_write_fpstate(hv_vcpuid_t vcpu, const void *buf, size_t size)
{
	if (size < 416)
		return (-1);
	memcpy(state((int)vcpu)->xmm, (const char *)buf + 160, 256);
	vcpus[vcpu].changed = true;
	return (0);
}

#ifdef __linux__
uint64_t uvm_kvm_tsc_hz(void);
uint64_t uvm_kvm_tsc_hz(void) { return (uvm_host_tsc_hz()); }
#endif
