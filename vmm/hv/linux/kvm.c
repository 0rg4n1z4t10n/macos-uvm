/*
 * The VMM's hypervisor calls (struct vmm_ops) on Linux's KVM, in place of
 * vmm/intel/ on Hypervisor.framework.
 *
 * KVM only runs the CPU: the interrupt controllers and timers are the VMM's
 * own, as on macOS, so KVM gets no in-kernel irqchip.
 *
 * KVM decodes the instruction behind an I/O or MMIO exit itself and wants the
 * data in struct kvm_run, while vmm.c and the device code work on registers.
 * So each access is shown to them as if made through RAX, whose real value
 * is put back before the guest runs on.
 */
#include <errno.h>
#include <fcntl.h>
#include <linux/kvm.h>
#include <pthread.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include <Hypervisor/hv.h>
#include <xhyve/support/misc.h>
#include <xhyve/support/specialreg.h>
#include <xhyve/uvm_kboot.h>
#include <xhyve/vmm/vmm.h>
#include <xhyve/vmm/vmm_host.h>
#include <xhyve/vmm/vmm_instruction_emul.h>
#include <xhyve/vmm/vmm_lapic.h>
#include <xhyve/vmm/vmm_stat.h>
#include <xhyve/vmm/x86.h>
#include <xhyve/vmm/io/vatpic.h>
#include <xhyve/vmm/io/vlapic.h>
#include <xhyve/vmm/io/vlapic_priv.h>
#include "kvm.h"
#ifdef UVM_KEPT
#include "../keep/keep.h"
#endif

#define KICK_SIGNAL SIGRTMIN
#define MAX_SLOTS 32
#define MSR_AMD_NB_CFG 0xc001001f	/* Linux on AMD takes these for granted */
#define MSR_AMD_DE_CFG 0xc0011029
#define MSR_AMD_SYSCFG 0xc0010010
#define MSR_AMD_HWCR 0xc0010015
#define HWCR_TSC_FREQ_SEL (1u << 24)	/* the TSC runs at the base clock */
#define SYNCED (KVM_SYNC_X86_REGS | KVM_SYNC_X86_SREGS | KVM_SYNC_X86_EVENTS)

enum access_state {
	NO_ACCESS,
	SHOWN,		/* the VMM is working on it */
	DONE		/* KVM has to finish the instruction */
};

struct access {
	enum access_state state;
	uint32_t kind;	/* KVM_EXIT_IO, _MMIO, _X86_RDMSR or _X86_WRMSR */
	uint8_t *data;
	uint64_t gpa;
	uint32_t left;	/* bytes the VMM hasn't seen yet */
	uint8_t size;
	bool in;
	uint64_t rax, rdx;
};

struct vcpu_kvm {
	int fd;
	pthread_t thread;
	struct kvm_run *run;
	struct kvm_regs regs;	/* what KVM has */
	struct kvm_sregs sregs;
	uint64_t nextrip;
	bool events_changed, refused_msr, started;
	struct access acc;
	uint64_t exits[64], vectors[256], last_rip;
	uint64_t left_at, cost_key;
	uint32_t last_exit, last_port;
	uint64_t last_gpa;
};

struct apic_page {
	uint32_t reg[XHYVE_PAGE_SIZE / 4];
} __aligned(XHYVE_PAGE_SIZE);

static int kvm_fd = -1, vm_fd = -1;
static int run_size;
static uint64_t tsc_hz;
static struct vm *the_vm;
static struct vcpu_kvm vcpus[VM_MAXCPU];
static struct apic_page apic_pages[VM_MAXCPU];

static struct { uint64_t gpa, size; bool used; } slots[MAX_SLOTS];
static pthread_mutex_t slots_lock = PTHREAD_MUTEX_INITIALIZER;

/* The last things that happened, for uvm_dump_vcpus(). */
#define RECENT 48
static struct { uint8_t vcpu, what; bool in; uint32_t n; uint64_t rip, where, val; } recent[RECENT];
static uint32_t recent_next;

static void
note(int vcpuid, uint32_t what, bool in, uint32_t n, uint64_t where, uint64_t val)
{
	uint32_t i = __atomic_fetch_add(&recent_next, 1, __ATOMIC_RELAXED) % RECENT;

	recent[i].vcpu = (uint8_t)vcpuid;
	recent[i].what = (uint8_t)what;
	recent[i].in = in;
	recent[i].n = n;
	recent[i].rip = vcpus[vcpuid].regs.rip;
	recent[i].where = where;
	recent[i].val = val;
}

/* UVM_KVM_COSTS=1: at the end, how often the guest left for what, and the time until it went on. */
#define COSTS 4096
static struct cost { uint64_t key, count, ns; } costs[COSTS];
static bool costs_on;
static uint64_t guest_ns;

static uint64_t
now_ns(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return ((uint64_t)t.tv_sec * 1000000000 + (uint64_t)t.tv_nsec);
}

static void
cost(const struct kvm_run *run, uint64_t *key)
{
	uint64_t where = 0;
	bool in = false;

	switch (run->exit_reason) {
	case KVM_EXIT_IO:
		where = run->io.port, in = run->io.direction == KVM_EXIT_IO_IN;
		break;
	case KVM_EXIT_MMIO:
		where = run->mmio.phys_addr, in = !run->mmio.is_write;
		break;
	case KVM_EXIT_X86_RDMSR:
	case KVM_EXIT_X86_WRMSR:
		where = run->msr.index;
		break;
	}
	*key = 1ull << 63 | (uint64_t)run->exit_reason << 56 | (uint64_t)in << 55 | (where & ((1ull << 48) - 1));
}

static void
add_cost(uint64_t key, uint64_t ns)
{
	uint64_t none;

	for (uint64_t i = key * 0x9e3779b97f4a7c15ull >> 52, n = 0; n < COSTS; i = (i + 1) % COSTS, n++) {
		none = 0;
		if (costs[i].key == key || __atomic_compare_exchange_n(&costs[i].key, &none, key, false,
		    __ATOMIC_RELAXED, __ATOMIC_RELAXED) || none == key) {
			__atomic_fetch_add(&costs[i].count, 1, __ATOMIC_RELAXED);
			__atomic_fetch_add(&costs[i].ns, ns, __ATOMIC_RELAXED);
			return;
		}
	}
}

static int
more_first(const void *a, const void *b)
{
	const struct cost *x = a, *y = b;

	return (x->count < y->count) - (x->count > y->count);
}

static void
print_costs(void)
{
	static struct cost c[COSTS];
	static const char *names[128] = {
		[KVM_EXIT_IO] = "io", [KVM_EXIT_HLT] = "hlt", [KVM_EXIT_MMIO] = "mmio",
		[KVM_EXIT_IRQ_WINDOW_OPEN] = "window", [KVM_EXIT_INTR] = "kick", [KVM_EXIT_SET_TPR] = "tpr",
		[KVM_EXIT_X86_RDMSR] = "rdmsr", [KVM_EXIT_X86_WRMSR] = "wrmsr",
	};
	uint64_t count = 0, ns = 0;

	memcpy(c, costs, sizeof(c));
	qsort(c, COSTS, sizeof(c[0]), more_first);
	for (size_t i = 0; i < COSTS && c[i].count != 0; i++) {
		uint32_t reason = c[i].key >> 56 & 127;

		count += c[i].count;
		if (reason != KVM_EXIT_HLT)
			ns += c[i].ns;
		fprintf(stderr, "uvm-vmm: cost %7llu times %9llu us %s%s %#llx\n", (unsigned long long)c[i].count,
		    (unsigned long long)c[i].ns / 1000, names[reason] != NULL ? names[reason] : "other",
		    reason == KVM_EXIT_IO || reason == KVM_EXIT_MMIO ? c[i].key >> 55 & 1 ? " read" : " write" : "",
		    (unsigned long long)c[i].key & ((1ull << 48) - 1));
	}
	fprintf(stderr, "uvm-vmm: cost %7llu exits, %llu us outside KVM without hlt, %llu us in KVM\n",
	    (unsigned long long)count, (unsigned long long)ns / 1000, (unsigned long long)guest_ns / 1000);
}

uint64_t
uvm_kvm_tsc_hz(void)
{
	return (tsc_hz);
}

static int
set_slot(uint32_t slot, const void *uva, uint64_t gpa, size_t size, bool readonly)
{
	struct kvm_userspace_memory_region r = {
		.slot = slot,
		.flags = readonly ? KVM_MEM_READONLY : 0,
		.guest_phys_addr = gpa,
		.memory_size = size,
		.userspace_addr = (uintptr_t)uva,
	};

	return (ioctl(vm_fd, KVM_SET_USER_MEMORY_REGION, &r));
}

/* UVM_KVM_MEMORY: small (4 kB pages) or touched (small, all there from the start) instead of 2 MB pages. */
void uvm_kvm_memory(void *object, size_t size);
void
uvm_kvm_memory(void *object, size_t size)
{
	const char *how = getenv("UVM_KVM_MEMORY");

	if (how == NULL || *how == '\0') {
		madvise(object, size, MADV_HUGEPAGE);
		return;
	}
	madvise(object, size, MADV_NOHUGEPAGE);
	if (strcmp(how, "touched") == 0 && madvise(object, size, MADV_POPULATE_WRITE) != 0)
		perror("kvm: MADV_POPULATE_WRITE");
}

hv_return_t
hv_vm_map(const void *uva, uint64_t gpa, size_t size, unsigned flags)
{
	int error = -1;

	pthread_mutex_lock(&slots_lock);
	for (uint32_t i = 0; i < MAX_SLOTS; i++) {
		if (slots[i].used)
			continue;
		error = set_slot(i, uva, gpa, size, (flags & HV_MEMORY_WRITE) == 0);
		if (error == 0) {
			slots[i].used = true;
			slots[i].gpa = gpa;
			slots[i].size = size;
		} else {
			error = errno;
		}
		break;
	}
	pthread_mutex_unlock(&slots_lock);
	return (error);
}

hv_return_t
hv_vm_unmap(uint64_t gpa, size_t size)
{
	int error = ENOENT;

	pthread_mutex_lock(&slots_lock);
	for (uint32_t i = 0; i < MAX_SLOTS; i++)
		if (slots[i].used && slots[i].gpa == gpa && slots[i].size == size) {
			error = set_slot(i, NULL, gpa, 0, false) == 0 ? 0 : errno;
			slots[i].used = false;
			break;
		}
	pthread_mutex_unlock(&slots_lock);
	return (error);
}

/* Only used to freeze a VM whose vCPUs have all stopped. */
hv_return_t
hv_vm_protect(uint64_t gpa, size_t size, unsigned flags)
{
	(void)gpa, (void)size, (void)flags;
	return (0);
}

/* The start of an XSAVE area is the FXSAVE layout that callers expect. */
hv_return_t
hv_vcpu_read_fpstate(hv_vcpuid_t vcpu, void *buf, size_t size)
{
	struct kvm_xsave x;

	if (size > sizeof(x) || ioctl(vcpus[vcpu].fd, KVM_GET_XSAVE, &x) != 0)
		return (-1);
	memcpy(buf, &x, size);
	return (0);
}

hv_return_t
hv_vcpu_write_fpstate(hv_vcpuid_t vcpu, const void *buf, size_t size)
{
	struct kvm_xsave x;

	if (size > sizeof(x) || ioctl(vcpus[vcpu].fd, KVM_GET_XSAVE, &x) != 0)
		return (-1);
	memcpy(&x, buf, size);
	return (ioctl(vcpus[vcpu].fd, KVM_SET_XSAVE, &x) == 0 ? 0 : -1);
}

static void
on_kick(int sig)
{
	(void)sig;
}

static void
enable_cap(uint32_t cap, uint64_t arg)
{
	struct kvm_enable_cap c = { .cap = cap, .args = { arg } };

	if (ioctl(vm_fd, KVM_ENABLE_CAP, &c) != 0)
		xhyve_abort("kvm: KVM_ENABLE_CAP %u: %s\n", cap, strerror(errno));
}

/*
 * The MSRs that belong to the CPU go to KVM. All others come to the VMM, which
 * answers the same few as on macOS.
 */
static void
filter_msrs(void)
{
	static uint8_t ones[8] = { 255, 255, 255, 255, 255, 255, 255, 255 };
	static const struct { uint32_t base, n; } own[] = {
		{ MSR_TSC, 1 }, { MSR_SYSENTER_CS_MSR, 3 }, { MSR_PAT, 1 },
		{ MSR_EFER, 5 }, { MSR_FSBASE, 4 },
	};
	struct kvm_msr_filter f = { .flags = KVM_MSR_FILTER_DEFAULT_DENY };

	for (size_t i = 0; i < nitems(own); i++)
		f.ranges[i] = (struct kvm_msr_filter_range){
			.flags = KVM_MSR_FILTER_READ | KVM_MSR_FILTER_WRITE,
			.base = own[i].base, .nmsrs = own[i].n, .bitmap = ones,
		};
	if (ioctl(vm_fd, KVM_X86_SET_MSR_FILTER, &f) != 0)
		xhyve_abort("kvm: KVM_X86_SET_MSR_FILTER: %s\n", strerror(errno));
}

#ifdef UVM_KEPT
/* What stays when a guest is over, and how a new processor was. */
struct kept_vm {
	int kvm_fd, vm_fd, run_size;
	uint32_t msrs;
	uint32_t msr[1024];
};
struct kept_cpu {
	int fd;
	struct kvm_run *run;
	struct kvm_regs regs;
	struct kvm_sregs sregs;
	struct kvm_vcpu_events events;
	struct kvm_debugregs debug;
	struct kvm_xsave xsave;
	struct kvm_xcrs xcrs;
	struct kvm_mp_state mp;
	bool has_cpuid;
	uint32_t msrs;
	struct kvm_msr_entry msr[1024];
};

static int
one_msr(int fd, unsigned long how, struct kvm_msr_entry *e)
{
	struct { struct kvm_msrs m; struct kvm_msr_entry e; } one = { .m.nmsrs = 1, .e = *e };
	int n = ioctl(fd, how, &one);

	*e = one.e;
	return (n);
}

static void
keep_vm(void)
{
	struct kept_vm *k = uvm_keep->real.calloc(1, sizeof(*k));
	struct { struct kvm_msr_list l; uint32_t room[1024]; } list = { .l.nmsrs = 1024 };

	if (k == NULL || ioctl(kvm_fd, KVM_GET_MSR_INDEX_LIST, &list) != 0)
		xhyve_abort("kvm: KVM_GET_MSR_INDEX_LIST: %s\n", strerror(errno));
	*k = (struct kept_vm){ .kvm_fd = kvm_fd, .vm_fd = vm_fd, .run_size = run_size, .msrs = list.l.nmsrs };
	memcpy(k->msr, list.l.indices, list.l.nmsrs * sizeof(uint32_t));
	uvm_keep->vm = k;
}

static void
remember_cpu(int vcpuid)
{
	const struct kept_vm *vm = uvm_keep->vm;
	struct vcpu_kvm *v = &vcpus[vcpuid];
	struct kept_cpu *k = uvm_keep->real.calloc(1, sizeof(*k));

	if (k == NULL || ioctl(v->fd, KVM_GET_REGS, &k->regs) != 0 || ioctl(v->fd, KVM_GET_SREGS, &k->sregs) != 0 ||
	    ioctl(v->fd, KVM_GET_VCPU_EVENTS, &k->events) != 0 || ioctl(v->fd, KVM_GET_DEBUGREGS, &k->debug) != 0 ||
	    ioctl(v->fd, KVM_GET_XSAVE, &k->xsave) != 0 || ioctl(v->fd, KVM_GET_XCRS, &k->xcrs) != 0 ||
	    ioctl(v->fd, KVM_GET_MP_STATE, &k->mp) != 0)
		xhyve_abort("kvm: the state of the new vCPU %d: %s\n", vcpuid, strerror(errno));
	k->fd = v->fd;
	k->run = v->run;
	for (uint32_t i = 0; i < vm->msrs; i++) {
		k->msr[k->msrs].index = vm->msr[i];
		if (one_msr(v->fd, KVM_GET_MSRS, &k->msr[k->msrs]) == 1 && vm->msr[i] != MSR_TSC)
			k->msrs++;
	}
	uvm_keep->cpu[vcpuid] = k;
}

static void
renew_cpu(int vcpuid)
{
	struct kept_cpu *k = uvm_keep->cpu[vcpuid];
	struct kvm_msr_entry clock = { .index = MSR_TSC };

	k->events.flags = KVM_VCPUEVENT_VALID_NMI_PENDING | KVM_VCPUEVENT_VALID_SHADOW;
	if (ioctl(k->fd, KVM_SET_SREGS, &k->sregs) != 0 || ioctl(k->fd, KVM_SET_REGS, &k->regs) != 0 ||
	    ioctl(k->fd, KVM_SET_XCRS, &k->xcrs) != 0 || ioctl(k->fd, KVM_SET_XSAVE, &k->xsave) != 0 ||
	    ioctl(k->fd, KVM_SET_DEBUGREGS, &k->debug) != 0 || ioctl(k->fd, KVM_SET_VCPU_EVENTS, &k->events) != 0 ||
	    ioctl(k->fd, KVM_SET_MP_STATE, &k->mp) != 0)
		xhyve_abort("kvm: vCPU %d can't be made new: %s\n", vcpuid, strerror(errno));
	for (uint32_t i = 0; i < k->msrs; i++) {
		struct kvm_msr_entry now = { .index = k->msr[i].index }, first = k->msr[i];

		if (one_msr(k->fd, KVM_GET_MSRS, &now) == 1 && now.data != first.data && one_msr(k->fd, KVM_SET_MSRS, &first) != 1)
			xhyve_abort("kvm: MSR %#x of vCPU %d can't be made new\n", first.index, vcpuid);
	}
	one_msr(k->fd, KVM_SET_MSRS, &clock);
}

void
uvm_keep_unmap(void)
{
	for (uint32_t i = 0; i < MAX_SLOTS; i++)
		if (slots[i].used)
			hv_vm_unmap(slots[i].gpa, slots[i].size);
	for (int i = 0; i < KEEP_CPUS; i++) {
		struct kept_cpu *k = uvm_keep->cpu[i];

		if (k == NULL)
			continue;
		/* KVM still has to finish the guest's last access, which changes registers. */
		k->run->kvm_dirty_regs = 0;
		k->run->kvm_valid_regs = 0;
		k->run->immediate_exit = 1;
		(void)ioctl(k->fd, KVM_RUN, 0);
		memset(k->run, 0, (size_t)run_size);
	}
}
#endif

static int
kvm_init(void)
{
	struct sigaction sa = { .sa_handler = on_kick };

	if ((costs_on = getenv("UVM_KVM_COSTS") != NULL))
		atexit(print_costs);
#ifdef UVM_KEPT
	const struct kept_vm *k = uvm_keep->vm;

	if (k != NULL) {
		kvm_fd = k->kvm_fd;
		vm_fd = k->vm_fd;
		run_size = k->run_size;
		sigaction(KICK_SIGNAL, &sa, NULL);
		return (0);
	}
#endif
	if ((kvm_fd = open("/dev/kvm", O_RDWR | O_CLOEXEC)) < 0) {
		perror("/dev/kvm");
		return (ENXIO);
	}
	if (ioctl(kvm_fd, KVM_GET_API_VERSION, 0) != KVM_API_VERSION ||
	    (vm_fd = ioctl(kvm_fd, KVM_CREATE_VM, 0)) < 0) {
		perror("KVM_CREATE_VM");
		return (ENXIO);
	}
	run_size = ioctl(kvm_fd, KVM_GET_VCPU_MMAP_SIZE, 0);
	if ((ioctl(kvm_fd, KVM_CHECK_EXTENSION, KVM_CAP_SYNC_REGS) & SYNCED) != SYNCED) {
		fprintf(stderr, "kvm: no KVM_CAP_SYNC_REGS\n");
		return (ENXIO);
	}
	enable_cap(KVM_CAP_X86_USER_SPACE_MSR,
	    KVM_MSR_EXIT_REASON_FILTER | KVM_MSR_EXIT_REASON_UNKNOWN | KVM_MSR_EXIT_REASON_INVAL);
	filter_msrs();
	sigaction(KICK_SIGNAL, &sa, NULL);
#ifdef UVM_KEPT
	kvm_fd = uvm_keep_file(kvm_fd);
	vm_fd = uvm_keep_file(vm_fd);
	keep_vm();
#endif
	return (0);
}

static int
kvm_cleanup(void)
{
	return (0);
}

static void *
kvm_vm_init(struct vm *vm)
{
	the_vm = vm;
	memset(apic_pages, 0, sizeof(apic_pages));
	return (vm);
}

static void
kvm_vm_cleanup(void *arg)
{
	(void)arg;
}

static void
new_vcpu(int vcpuid)
{
	struct vcpu_kvm *v = &vcpus[vcpuid];

	if ((v->fd = ioctl(vm_fd, KVM_CREATE_VCPU, vcpuid)) < 0)
		xhyve_abort("kvm: KVM_CREATE_VCPU %d: %s\n", vcpuid, strerror(errno));
#ifdef UVM_KEPT
	v->fd = uvm_keep_file(v->fd);
	v->run = uvm_keep->real.mmap(NULL, (size_t)run_size, PROT_READ | PROT_WRITE, MAP_SHARED, v->fd, 0);
#else
	v->run = mmap(NULL, (size_t)run_size, PROT_READ | PROT_WRITE, MAP_SHARED, v->fd, 0);
#endif
	if (v->run == MAP_FAILED)
		xhyve_abort("kvm: mmap of vCPU %d: %s\n", vcpuid, strerror(errno));
}

static int
kvm_vcpu_init(void *arg, int vcpuid)
{
	struct vcpu_kvm *v = &vcpus[vcpuid];
	long khz;

	(void)arg;
	v->thread = pthread_self();
#ifdef UVM_KEPT
	const struct kept_cpu *k = uvm_keep->cpu[vcpuid];

	if (k != NULL) {
		renew_cpu(vcpuid);
		v->fd = k->fd;
		v->run = k->run;
	} else {
		new_vcpu(vcpuid);
		remember_cpu(vcpuid);
	}
#else
	new_vcpu(vcpuid);
#endif
	if (tsc_hz == 0 && (khz = ioctl(v->fd, KVM_GET_TSC_KHZ, 0)) > 0)
		tsc_hz = (uint64_t)khz * 1000;
	if (ioctl(v->fd, KVM_GET_REGS, &v->regs) != 0 || ioctl(v->fd, KVM_GET_SREGS, &v->sregs) != 0 ||
	    ioctl(v->fd, KVM_GET_VCPU_EVENTS, &v->run->s.regs.events) != 0)
		xhyve_abort("kvm: registers of vCPU %d: %s\n", vcpuid, strerror(errno));
	v->run->s.regs.regs = v->regs;
	v->run->s.regs.sregs = v->sregs;
	v->run->kvm_valid_regs = SYNCED;
	v->nextrip = ~0ull;
	return (0);
}

static void
kvm_vcpu_cleanup(void *arg, int vcpuid)
{
	(void)arg, (void)vcpuid;
}

static uint32_t
supported(const struct kvm_cpuid2 *s, uint32_t leaf, uint32_t sub, int reg)
{
	for (uint32_t i = 0; i < s->nent; i++) {
		const struct kvm_cpuid_entry2 *e = &s->entries[i];

		if (e->function == leaf && ((e->flags & KVM_CPUID_FLAG_SIGNIFCANT_INDEX) == 0 || e->index == sub))
			return (reg == 0 ? e->eax : reg == 1 ? e->ebx : reg == 2 ? e->ecx : e->edx);
	}
	return (0);
}

/*
 * UVM_KVM_INTEL=1: show the guest an Intel Penryn with the host's instructions.
 * XNU starts only on the Intel models that Macs had. UVM_VMM_CPU_MODEL names another one.
 */
static void
pose_as_intel(struct kvm_cpuid2 *t)
{
	for (uint32_t i = 0; i < t->nent; i++) {
		struct kvm_cpuid_entry2 *e = &t->entries[i];
		uint32_t caches[3][4] = {	/* 32 kB of data, 32 kB of code, 4 MB for both */
			{ 0x121, 7 << 22 | 63, 63 }, { 0x122, 7 << 22 | 63, 63 }, { 0x143, 15 << 22 | 63, 4095 },
		};

		switch (e->function) {
		case 0:
			e->ebx = 0x756e6547, e->edx = 0x49656e69, e->ecx = 0x6c65746e;
			break;
		case 1:
			if (getenv("UVM_VMM_CPU_MODEL") == NULL)
				e->eax = 0x10677;
			break;
		case 2:
			e->eax = 1, e->ebx = e->ecx = 0, e->edx = 0x2c307d;
			break;
		case 4:
			if (e->index < 3)
				e->eax = caches[e->index][0], e->ebx = caches[e->index][1], e->ecx = caches[e->index][2], e->edx = 1;
			break;
		case 0x80000000:
			e->eax = 0x80000008, e->ebx = e->ecx = e->edx = 0;
			break;
		case 0x80000001:
			e->eax = e->ebx = 0;
			e->ecx &= 1;
			e->edx &= AMDID_SYSCALL | AMDID_NX | AMDID_PAGE1GB | AMDID_LM;
			break;
		case 0x80000005:
			e->eax = e->ebx = e->ecx = e->edx = 0;
			break;
		case 0x80000006:
			e->eax = e->ebx = e->edx = 0, e->ecx = 0x10008040;
			break;
		}
	}
}

/*
 * What x86_emulate_cpuid() answers on macOS, less what KVM can't do. KVM keeps
 * the bits that depend on the guest's state (OSXSAVE, XSAVE size) up to date.
 */
static void
set_cpuid(int vcpuid)
{
	enum { MAX = 200 };
	size_t size = sizeof(struct kvm_cpuid2) + MAX * sizeof(struct kvm_cpuid_entry2);
	struct kvm_cpuid2 *s = calloc(1, size), *t = calloc(1, size);
	const uint32_t bases[] = { 0, 0x40000000, 0x80000000 };
	uint32_t r[4], max, subs;

	s->nent = MAX;
	if (ioctl(kvm_fd, KVM_GET_SUPPORTED_CPUID, s) != 0)
		xhyve_abort("kvm: KVM_GET_SUPPORTED_CPUID: %s\n", strerror(errno));
	for (size_t b = 0; b < nitems(bases); b++) {
		r[0] = bases[b], r[1] = r[2] = r[3] = 0;
		x86_emulate_cpuid(the_vm, vcpuid, &r[0], &r[1], &r[2], &r[3]);
		max = r[0];
		for (uint32_t leaf = bases[b]; leaf <= max && t->nent < MAX; leaf++) {
			subs = leaf == 4 || leaf == 0x8000001d ? 6 : leaf == 7 || leaf == 0x14 ? 2 :
			    leaf == 0xb || leaf == 0x1f ? 3 : leaf == 0xd ? 3 : 1;
			for (uint32_t sub = 0; sub < subs && t->nent < MAX; sub++) {
				struct kvm_cpuid_entry2 *e = &t->entries[t->nent++];

				r[0] = leaf, r[1] = 0, r[2] = sub, r[3] = 0;
				x86_emulate_cpuid(the_vm, vcpuid, &r[0], &r[1], &r[2], &r[3]);
				if (leaf == 1) {
					/* No TSC deadlines: newer KVMs keep writes to IA32_TSC_DEADLINE and drop them. */
					r[2] &= supported(s, 1, 0, 2) | CPUID2_HV | CPUID2_X2APIC;
					r[3] &= supported(s, 1, 0, 3) | CPUID_HTT;
				} else if (leaf == 7) {
					r[1] &= supported(s, 7, sub, 1);
				} else if (leaf == 0x80000001) {
					r[2] &= supported(s, leaf, 0, 2);
					r[3] &= supported(s, leaf, 0, 3);
				} else if (leaf == 0xd && sub == 0) {
					r[2] = r[0] & XFEATURE_ENABLED_AVX ? 0x340 : 0x240;
				}
				*e = (struct kvm_cpuid_entry2){
					.function = leaf, .index = sub,
					.flags = subs > 1 ? KVM_CPUID_FLAG_SIGNIFCANT_INDEX : 0,
					.eax = r[0], .ebx = r[1], .ecx = r[2], .edx = r[3],
				};
			}
		}
	}
	if (getenv("UVM_KVM_INTEL") != NULL)
		pose_as_intel(t);
	if (ioctl(vcpus[vcpuid].fd, KVM_SET_CPUID2, t) != 0)
		xhyve_abort("kvm: KVM_SET_CPUID2 with %u entries: %s\n", t->nent, strerror(errno));
	free(s);
	free(t);
}

static uint64_t *
reg_ptr(struct vcpu_kvm *v, enum vm_reg_name reg)
{
	struct kvm_regs *r = &v->run->s.regs.regs;
	struct kvm_sregs *s = &v->run->s.regs.sregs;

	switch (reg) {
	case VM_REG_GUEST_RAX: return ((uint64_t *)&r->rax);
	case VM_REG_GUEST_RBX: return ((uint64_t *)&r->rbx);
	case VM_REG_GUEST_RCX: return ((uint64_t *)&r->rcx);
	case VM_REG_GUEST_RDX: return ((uint64_t *)&r->rdx);
	case VM_REG_GUEST_RSI: return ((uint64_t *)&r->rsi);
	case VM_REG_GUEST_RDI: return ((uint64_t *)&r->rdi);
	case VM_REG_GUEST_RBP: return ((uint64_t *)&r->rbp);
	case VM_REG_GUEST_RSP: return ((uint64_t *)&r->rsp);
	case VM_REG_GUEST_R8: return ((uint64_t *)&r->r8);
	case VM_REG_GUEST_R9: return ((uint64_t *)&r->r9);
	case VM_REG_GUEST_R10: return ((uint64_t *)&r->r10);
	case VM_REG_GUEST_R11: return ((uint64_t *)&r->r11);
	case VM_REG_GUEST_R12: return ((uint64_t *)&r->r12);
	case VM_REG_GUEST_R13: return ((uint64_t *)&r->r13);
	case VM_REG_GUEST_R14: return ((uint64_t *)&r->r14);
	case VM_REG_GUEST_R15: return ((uint64_t *)&r->r15);
	case VM_REG_GUEST_RIP: return ((uint64_t *)&r->rip);
	case VM_REG_GUEST_RFLAGS: return ((uint64_t *)&r->rflags);
	case VM_REG_GUEST_CR0: return ((uint64_t *)&s->cr0);
	case VM_REG_GUEST_CR2: return ((uint64_t *)&s->cr2);
	case VM_REG_GUEST_CR3: return ((uint64_t *)&s->cr3);
	case VM_REG_GUEST_CR4: return ((uint64_t *)&s->cr4);
	case VM_REG_GUEST_EFER: return ((uint64_t *)&s->efer);
	default: return (NULL);
	}
}

static struct kvm_segment *
seg_ptr(struct vcpu_kvm *v, enum vm_reg_name reg)
{
	struct kvm_sregs *s = &v->run->s.regs.sregs;

	switch (reg) {
	case VM_REG_GUEST_ES: return (&s->es);
	case VM_REG_GUEST_CS: return (&s->cs);
	case VM_REG_GUEST_SS: return (&s->ss);
	case VM_REG_GUEST_DS: return (&s->ds);
	case VM_REG_GUEST_FS: return (&s->fs);
	case VM_REG_GUEST_GS: return (&s->gs);
	case VM_REG_GUEST_LDTR: return (&s->ldt);
	case VM_REG_GUEST_TR: return (&s->tr);
	default: return (NULL);
	}
}

static int
kvm_getreg(void *arg, int vcpuid, enum vm_reg_name reg, uint64_t *val)
{
	struct vcpu_kvm *v = &vcpus[vcpuid];
	struct kvm_debugregs d;
	uint64_t *p;

	(void)arg;
	if ((p = reg_ptr(v, reg)) != NULL)
		*val = *p;
	else if (seg_ptr(v, reg) != NULL)
		*val = seg_ptr(v, reg)->selector;
	else if (reg == VM_REG_GUEST_INTR_SHADOW)
		*val = v->run->s.regs.events.interrupt.shadow != 0;
	else if (reg == VM_REG_GUEST_DR7 && ioctl(v->fd, KVM_GET_DEBUGREGS, &d) == 0)
		*val = d.dr7;
	else
		return (EINVAL);
	return (0);
}

static int
kvm_setreg(void *arg, int vcpuid, enum vm_reg_name reg, uint64_t val)
{
	struct vcpu_kvm *v = &vcpus[vcpuid];
	struct kvm_vcpu_events *ev = &v->run->s.regs.events;
	struct kvm_debugregs d;
	uint64_t *p;

	(void)arg;
	if ((p = reg_ptr(v, reg)) != NULL) {
		*p = val;
	} else if (seg_ptr(v, reg) != NULL) {
		seg_ptr(v, reg)->selector = (uint16_t)val;
	} else if (reg == VM_REG_GUEST_INTR_SHADOW) {
		if (val != 0)
			return (EINVAL);
		if (ev->interrupt.shadow != 0) {
			ev->interrupt.shadow = 0;
			ev->flags |= KVM_VCPUEVENT_VALID_SHADOW;
			v->events_changed = true;
		}
	} else if (reg == VM_REG_GUEST_DR7) {
		if (ioctl(v->fd, KVM_GET_DEBUGREGS, &d) != 0)
			return (EINVAL);
		d.dr7 = val;
		if (ioctl(v->fd, KVM_SET_DEBUGREGS, &d) != 0)
			return (EINVAL);
	} else {
		return (EINVAL);
	}
	return (0);
}

/* struct seg_desc has the access rights in the VMCS format. */
static int
kvm_getdesc(void *arg, int vcpuid, enum vm_reg_name reg, struct seg_desc *desc)
{
	struct vcpu_kvm *v = &vcpus[vcpuid];
	struct kvm_sregs *s = &v->run->s.regs.sregs;
	struct kvm_segment *g;

	(void)arg;
	if (reg == VM_REG_GUEST_GDTR || reg == VM_REG_GUEST_IDTR) {
		struct kvm_dtable *t = reg == VM_REG_GUEST_GDTR ? &s->gdt : &s->idt;

		*desc = (struct seg_desc){ .base = t->base, .limit = t->limit };
		return (0);
	}
	if ((g = seg_ptr(v, reg)) == NULL)
		return (EINVAL);
	desc->base = g->base;
	desc->limit = g->limit;
	desc->access = (uint32_t)(g->type | g->s << 4 | g->dpl << 5 | g->present << 7 |
	    g->avl << 12 | g->l << 13 | g->db << 14 | g->g << 15 | (g->unusable ? 1 << 16 : 0));
	return (0);
}

static int
kvm_setdesc(void *arg, int vcpuid, enum vm_reg_name reg, struct seg_desc *desc)
{
	struct vcpu_kvm *v = &vcpus[vcpuid];
	struct kvm_sregs *s = &v->run->s.regs.sregs;
	struct kvm_segment *g;
	uint32_t a = desc->access;

	(void)arg;
	if (reg == VM_REG_GUEST_GDTR || reg == VM_REG_GUEST_IDTR) {
		struct kvm_dtable *t = reg == VM_REG_GUEST_GDTR ? &s->gdt : &s->idt;

		t->base = desc->base;
		t->limit = (uint16_t)desc->limit;
		return (0);
	}
	if ((g = seg_ptr(v, reg)) == NULL)
		return (EINVAL);
	*g = (struct kvm_segment){
		.base = desc->base, .limit = desc->limit, .selector = g->selector,
		.type = a & 0xf, .s = a >> 4 & 1, .dpl = a >> 5 & 3, .present = a >> 7 & 1,
		.avl = a >> 12 & 1, .l = a >> 13 & 1, .db = a >> 14 & 1, .g = a >> 15 & 1,
		.unusable = a >> 16 & 1,
	};
	return (0);
}

int
uvm_vmx_getreg(int vcpu, enum vm_reg_name reg, uint64_t *val)
{
	return (kvm_getreg(NULL, vcpu, reg, val));
}

int
uvm_vmx_getdesc(int vcpu, enum vm_reg_name reg, struct seg_desc *desc)
{
	return (kvm_getdesc(NULL, vcpu, reg, desc));
}

static int
kvm_getcap(void *arg, int vcpu, enum vm_cap_type type, int *val)
{
	(void)arg, (void)vcpu, (void)type;
	*val = 0;
	return (0);
}

static int
kvm_setcap(void *arg, int vcpu, enum vm_cap_type type, int val)
{
	(void)arg, (void)vcpu, (void)type, (void)val;
	return (0);
}

/* MSRs, answered like vmx_msr.c does. */
static int
rdmsr(int vcpuid, uint32_t num, uint64_t *val, bool *retu)
{
	uint64_t ratio = tsc_hz / 100000000 & 0xff;

	if (lapic_msr(num))
		return (lapic_rdmsr(the_vm, vcpuid, num, val, retu));
	switch (num) {
	case MSR_MCG_CAP:
	case MSR_MCG_STATUS:
	case MSR_MTRRcap:
	case MSR_MTRRdefType:
	case MSR_MTRR4kBase ... MSR_MTRR4kBase + 8:
	case MSR_MTRR16kBase ... MSR_MTRR16kBase + 1:
	case MSR_MTRR64kBase:
	case MSR_AMD_NB_CFG:
	case MSR_AMD_DE_CFG:
	case MSR_AMD_SYSCFG:
		*val = 0;
		return (0);
	case MSR_AMD_HWCR:
		*val = HWCR_TSC_FREQ_SEL;
		return (0);
	case MSR_IA32_MISC_ENABLE:
		*val = 1 | 1 << 11 | 1 << 12;
		return (0);
	case MSR_PLATFORM_INFO:
		*val = ratio << 8 | ratio << 40;
		return (0);
	case MSR_TURBO_RATIO_LIMIT:
	case MSR_TURBO_RATIO_LIMIT1:
		*val = ratio * 0x0101010101010101ull;
		return (0);
	default:
		return (EINVAL);
	}
}

static int
wrmsr(int vcpuid, uint32_t num, uint64_t val, bool *retu)
{
	if (lapic_msr(num))
		return (lapic_wrmsr(the_vm, vcpuid, num, val, retu));
	switch (num) {
	case MSR_MCG_CAP:
	case MSR_MCG_STATUS:
	case MSR_MTRRdefType:
	case MSR_MTRR4kBase ... MSR_MTRR4kBase + 8:
	case MSR_MTRR16kBase ... MSR_MTRR16kBase + 1:
	case MSR_MTRR64kBase:
	case MSR_AMD_NB_CFG:
	case MSR_AMD_DE_CFG:
	case MSR_AMD_SYSCFG:
	case MSR_AMD_HWCR:
		return (0);
	case MSR_MTRRcap:
		vm_inject_gp(the_vm, vcpuid);
		return (0);
	case MSR_IA32_MISC_ENABLE:
		return (((val ^ (1 | 1 << 11 | 1 << 12)) & ~(1ull << 34)) != 0 ? EINVAL : 0);
	default:
		return (EINVAL);
	}
}

/* Show the next part of an access to vmm.c as an exit of its own. */
static void
show_access(struct vcpu_kvm *v, struct vm_exit *vme)
{
	struct access *a = &v->acc;
	struct kvm_regs *r = &v->run->s.regs.regs;
	uint64_t data = 0;

	if (a->kind == KVM_EXIT_MMIO)
		a->size = a->left >= 8 ? 8 : a->left >= 4 ? 4 : a->left >= 2 ? 2 : 1;
	if (!a->in)
		memcpy(&data, a->data, a->size);
	a->state = SHOWN;
	a->rax = r->rax;
	a->rdx = r->rdx;
	vme->rip = r->rip;
	vme->inst_length = 0;
	if (a->kind == KVM_EXIT_IO) {
		vme->exitcode = VM_EXITCODE_INOUT;
		vme->u.inout = (struct vm_inout){
			.bytes = a->size & 7, .in = a->in, .port = v->run->io.port, .eax = (uint32_t)data,
		};
	} else {
		static const uint8_t prefix[9] = { [2] = 0x66, [8] = 0x48 };
		struct vie *vie = &vme->u.inst_emul.vie;

		/* mov between RAX and (RAX); the address comes from the exit. */
		vme->exitcode = VM_EXITCODE_INST_EMUL;
		memset(&vme->u.inst_emul, 0, sizeof(vme->u.inst_emul));
		vme->u.inst_emul.gpa = a->gpa;
		vme->u.inst_emul.gla = VIE_INVALID_GLA;
		vme->u.inst_emul.paging.cpu_mode = CPU_MODE_64BIT;
		vme->u.inst_emul.paging.paging_mode = PAGING_MODE_64;
		vie->base_register = VM_REG_LAST;
		vie->index_register = VM_REG_LAST;
		vie->segment_register = VM_REG_LAST;
		if (prefix[a->size] != 0)
			vie->inst[vie->num_valid++] = prefix[a->size];
		vie->inst[vie->num_valid++] = (uint8_t)((a->in ? 0x8a : 0x88) | (a->size > 1));
		vie->inst[vie->num_valid++] = 0;
		/* So that the next instruction is the one KVM says. */
		vme->inst_length = vie->num_valid;
		vme->rip -= (uint64_t)vme->inst_length;
		if (!a->in)
			r->rax = data;
	}
}

/* Take the answer to what show_access() showed; true if there is more. */
static bool
take_access(int vcpuid)
{
	struct vcpu_kvm *v = &vcpus[vcpuid];
	struct access *a = &v->acc;
	struct kvm_regs *r = &v->run->s.regs.regs;
	uint64_t info, val = r->rax;

	if (a->kind == KVM_EXIT_X86_RDMSR || a->kind == KVM_EXIT_X86_WRMSR) {
		if (vm_entry_intinfo(the_vm, vcpuid, &info))
			v->run->msr.error = 1, v->refused_msr = true;
		else if (a->in)
			v->run->msr.data = (uint32_t)r->rax | r->rdx << 32;
		a->left = 0;
	} else {
		if (a->in)
			memcpy(a->data, &val, a->size);
		else
			memcpy(&val, a->data, a->size);
		if (a->kind != KVM_EXIT_IO || (v->run->io.port & 0xff00) != 0x300)
			note(vcpuid, a->kind, a->in, a->size, a->kind == KVM_EXIT_IO ? v->run->io.port : a->gpa,
		    a->size == 8 ? val : val & ((1ull << 8 * a->size) - 1));
		a->data += a->size;
		a->left -= a->size;
		if (a->kind == KVM_EXIT_MMIO)
			a->gpa += a->size;
	}
	r->rax = a->rax;
	r->rdx = a->rdx;
	a->state = DONE;
	return (a->left != 0);
}

/*
 * Give the vCPU what waits for it: an exception, an NMI, or an interrupt from
 * the 8259 or the local APIC.
 */
static void
inject(int vcpuid, struct vlapic *vlapic)
{
	struct vcpu_kvm *v = &vcpus[vcpuid];
	struct kvm_run *run = v->run;
	struct kvm_vcpu_events *ev = &run->s.regs.events;
	struct kvm_interrupt irq;
	uint64_t info;
	/* KVM drops an interrupt that comes with the #GP of a refused MSR access. */
	bool exception = v->refused_msr;
	int extint, vector;

	run->request_interrupt_window = 0;
	if (vm_entry_intinfo(the_vm, vcpuid, &info)) {
		ev->exception.injected = 1;
		ev->exception.nr = (uint8_t)info;
		ev->exception.has_error_code = (info & VM_INTINFO_DEL_ERRCODE) != 0;
		ev->exception.error_code = (uint32_t)(info >> 32);
		v->events_changed = exception = true;
	}
	if (vm_nmi_pending(the_vm, vcpuid)) {
		if (ioctl(v->fd, KVM_NMI, 0) != 0)
			xhyve_abort("kvm: KVM_NMI: %s\n", strerror(errno));
		vm_nmi_clear(the_vm, vcpuid);
	}
	extint = vm_extint_pending(the_vm, vcpuid);
	if (!extint && !vlapic_pending_intr(vlapic, &vector))
		return;
	if (exception || !run->ready_for_interrupt_injection) {
		run->request_interrupt_window = 1;
		return;
	}
	if (extint)
		vatpic_pending_intr(the_vm, &vector);
	irq.irq = (uint32_t)vector;
	if (ioctl(v->fd, KVM_INTERRUPT, &irq) != 0)
		xhyve_abort("kvm: KVM_INTERRUPT: %s\n", strerror(errno));
	run->ready_for_interrupt_injection = 0;
	v->vectors[vector & 0xff]++;
	note(vcpuid, 0, false, 0, (uint64_t)vector, 0);
	if (extint) {
		vm_extint_clear(the_vm, vcpuid);
		vatpic_intr_accepted(the_vm, vector);
	} else {
		vlapic_intr_accepted(vlapic, vector);
	}
	if (vm_extint_pending(the_vm, vcpuid) || vlapic_pending_intr(vlapic, NULL))
		run->request_interrupt_window = 1;
}

static void
kvm_vcpu_dump(void *arg, int vcpuid)
{
	struct vcpu_kvm *v = &vcpus[vcpuid];
	struct kvm_regs *r = &v->run->s.regs.regs;
	struct kvm_sregs *s = &v->run->s.regs.sregs;
	const struct { const char *name; struct kvm_segment *g; } segs[] = {
		{ "cs", &s->cs }, { "ds", &s->ds }, { "es", &s->es }, { "ss", &s->ss },
		{ "fs", &s->fs }, { "gs", &s->gs }, { "ldtr", &s->ldt }, { "tr", &s->tr },
	};

	(void)arg;
	fprintf(stderr, "rip %#llx rflags %#llx rsp %#llx rbp %#llx\n", r->rip, r->rflags, r->rsp, r->rbp);
	fprintf(stderr, "rax %#llx rbx %#llx rcx %#llx rdx %#llx rsi %#llx rdi %#llx\n",
	    r->rax, r->rbx, r->rcx, r->rdx, r->rsi, r->rdi);
	fprintf(stderr, "r8 %#llx r9 %#llx r10 %#llx r11 %#llx r12 %#llx r13 %#llx r14 %#llx r15 %#llx\n",
	    r->r8, r->r9, r->r10, r->r11, r->r12, r->r13, r->r14, r->r15);
	fprintf(stderr, "cr0 %#llx cr2 %#llx cr3 %#llx cr4 %#llx efer %#llx gdt %#llx/%#x idt %#llx/%#x\n",
	    s->cr0, s->cr2, s->cr3, s->cr4, s->efer, s->gdt.base, s->gdt.limit, s->idt.base, s->idt.limit);
	for (size_t i = 0; i < nitems(segs); i++)
		fprintf(stderr, "%s %#x base %#llx limit %#x type %#x s %d dpl %d p %d l %d db %d g %d%s\n",
		    segs[i].name, segs[i].g->selector, segs[i].g->base, segs[i].g->limit, segs[i].g->type,
		    segs[i].g->s, segs[i].g->dpl, segs[i].g->present, segs[i].g->l, segs[i].g->db, segs[i].g->g,
		    segs[i].g->unusable ? " unusable" : "");
}

void uvm_dump_vcpus(void);
void
uvm_dump_vcpus(void)
{
	static const char *names[] = {
		[KVM_EXIT_IO] = "io", [KVM_EXIT_HLT] = "hlt", [KVM_EXIT_MMIO] = "mmio",
		[KVM_EXIT_IRQ_WINDOW_OPEN] = "window", [KVM_EXIT_INTR] = "kick", [KVM_EXIT_SET_TPR] = "tpr",
		[KVM_EXIT_SHUTDOWN] = "shutdown", [KVM_EXIT_X86_RDMSR] = "rdmsr", [KVM_EXIT_X86_WRMSR] = "wrmsr",
	};

	for (int i = 0; i < VM_MAXCPU; i++) {
		struct vcpu_kvm *v = &vcpus[i];

		if (v->run == NULL)
			continue;
		fprintf(stderr, "uvm-vmm: vcpu%d last rip=%#llx exit=%u ioport=%#x mmio=%#llx |", i,
		    (unsigned long long)v->last_rip, v->last_exit, v->last_port, (unsigned long long)v->last_gpa);
		for (size_t k = 0; k < nitems(v->exits); k++)
			if (v->exits[k] != 0 && k < nitems(names) && names[k] != NULL)
				fprintf(stderr, " %s=%llu", names[k], (unsigned long long)v->exits[k]);
			else if (v->exits[k] != 0)
				fprintf(stderr, " %zu=%llu", k, (unsigned long long)v->exits[k]);
		fprintf(stderr, "\nuvm-vmm: vcpu%d injected:", i);
		for (int k = 0; k < 256; k++)
			if (v->vectors[k] != 0)
				fprintf(stderr, " v%d=%llu", k, (unsigned long long)v->vectors[k]);
		fprintf(stderr, "\nuvm-vmm: vcpu%d if=%d shadow=%d ready=%d window=%d injected=%d apic svr=%#x tpr=%#x ppr=%#x", i,
		    v->run->if_flag, v->run->s.regs.events.interrupt.shadow, v->run->ready_for_interrupt_injection,
		    v->run->request_interrupt_window, v->run->s.regs.events.interrupt.injected,
		    apic_pages[i].reg[0xf0 / 4], apic_pages[i].reg[0x80 / 4], apic_pages[i].reg[0xa0 / 4]);
		for (int k = 0; k < 8; k++)
			if (apic_pages[i].reg[(0x100 + 16 * k) / 4] != 0 || apic_pages[i].reg[(0x200 + 16 * k) / 4] != 0)
				fprintf(stderr, " isr%d=%#x irr%d=%#x", k, apic_pages[i].reg[(0x100 + 16 * k) / 4],
				    k, apic_pages[i].reg[(0x200 + 16 * k) / 4]);
		fprintf(stderr, "\n");
	}
	for (uint32_t k = recent_next < RECENT ? 0 : recent_next; k < (recent_next < RECENT ? recent_next : recent_next + RECENT); k++) {
		uint32_t i = k % RECENT;

		if (recent[i].what == 0)
			fprintf(stderr, "uvm-vmm: vcpu%d %#llx vector %#llx\n", recent[i].vcpu,
			    (unsigned long long)recent[i].rip, (unsigned long long)recent[i].where);
		else
			fprintf(stderr, "uvm-vmm: vcpu%d %#llx %s %s%u %#llx %#llx\n", recent[i].vcpu,
			    (unsigned long long)recent[i].rip, recent[i].what == KVM_EXIT_IO ? "port" : "mmio",
			    recent[i].in ? "r" : "w", recent[i].n, (unsigned long long)recent[i].where,
			    (unsigned long long)recent[i].val);
	}
}

/* What KVM_RUN came back with; true if the guest can go on at once. */
static bool
handle_exit(int vcpuid, struct vm_exit *vme)
{
	struct vcpu_kvm *v = &vcpus[vcpuid];
	struct kvm_run *run = v->run;
	bool retu = false;
	uint64_t val = 0;
	int error;

	vme->rip = run->s.regs.regs.rip;
	vme->inst_length = 0;
	vme->exitcode = VM_EXITCODE_BOGUS;
	switch (run->exit_reason) {
	case KVM_EXIT_IRQ_WINDOW_OPEN:
	case KVM_EXIT_SET_TPR:
	case KVM_EXIT_INTR:
		return (true);
	case KVM_EXIT_HLT:
		vme->exitcode = VM_EXITCODE_HLT;
		vme->u.hlt.rflags = run->s.regs.regs.rflags;
		return (false);
	case KVM_EXIT_IO:
		v->last_port = run->io.port;
		v->acc = (struct access){
			.kind = KVM_EXIT_IO, .in = run->io.direction == KVM_EXIT_IO_IN,
			.data = (uint8_t *)run + run->io.data_offset, .size = run->io.size,
			.left = run->io.count * run->io.size,
		};
		show_access(v, vme);
		return (false);
	case KVM_EXIT_MMIO:
		v->last_gpa = run->mmio.phys_addr;
		v->acc = (struct access){
			.kind = KVM_EXIT_MMIO, .in = !run->mmio.is_write, .data = run->mmio.data,
			.gpa = run->mmio.phys_addr, .left = run->mmio.len,
		};
		show_access(v, vme);
		return (false);
	case KVM_EXIT_X86_RDMSR:
	case KVM_EXIT_X86_WRMSR:
		run->msr.error = 0;
		v->acc = (struct access){
			.state = SHOWN, .kind = run->exit_reason, .in = run->exit_reason == KVM_EXIT_X86_RDMSR,
			.rax = run->s.regs.regs.rax, .rdx = run->s.regs.regs.rdx,
		};
		if (v->acc.in) {
			error = rdmsr(vcpuid, run->msr.index, &val, &retu);
			run->s.regs.regs.rax = (uint32_t)val;
			run->s.regs.regs.rdx = val >> 32;
		} else {
			error = wrmsr(vcpuid, run->msr.index, run->msr.data, &retu);
		}
		if (error != 0) {
			vme->exitcode = v->acc.in ? VM_EXITCODE_RDMSR : VM_EXITCODE_WRMSR;
			vme->u.msr.code = run->msr.index;
			vme->u.msr.wval = run->msr.data;
			return (false);
		}
		return (!retu);
	case KVM_EXIT_SHUTDOWN:
		fprintf(stderr, "kvm: triple fault on vCPU %d, exception %d, error %#x\n", vcpuid,
		    run->s.regs.events.exception.nr, run->s.regs.events.exception.error_code);
		kvm_vcpu_dump(NULL, vcpuid);
		vm_suspend(the_vm, VM_SUSPEND_TRIPLEFAULT);
		return (true);
	case KVM_EXIT_INTERNAL_ERROR:
		fprintf(stderr, "kvm: internal error %u on vCPU %d, data", run->internal.suberror, vcpuid);
		for (uint32_t i = 0; i < run->internal.ndata && i < 16; i++)
			fprintf(stderr, " %#llx", run->internal.data[i]);
		fprintf(stderr, "\n");
		break;
	case KVM_EXIT_FAIL_ENTRY:
		fprintf(stderr, "kvm: the CPU refused to run vCPU %d, reason %#llx\n", vcpuid,
		    run->fail_entry.hardware_entry_failure_reason);
		break;
	default:
		break;
	}
	vme->exitcode = VM_EXITCODE_VMX;
	vme->u.vmx.status = 0;
	vme->u.vmx.exit_reason = run->exit_reason;
	vme->u.vmx.exit_qualification = 0;
	vme->u.vmx.inst_type = vme->u.vmx.inst_error = 0;
	return (false);
}

static int
kvm_run_vcpu(void *arg, int vcpuid, register_t rip, void *rendezvous, void *suspend)
{
	struct vcpu_kvm *v = &vcpus[vcpuid];
	struct kvm_run *run = v->run;
	struct vlapic *vlapic = vm_lapic(the_vm, vcpuid);
	struct vm_exit *vme = vm_exitinfo(the_vm, vcpuid);
	uint64_t at = 0;
	uint8_t cr8;
	int error;

	(void)arg;
	if ((uint64_t)rip != v->nextrip)
		run->s.regs.regs.rip = (uint64_t)rip;
	if (!v->started) {
		run->s.regs.sregs.apic_base = vlapic_get_apicbase(vlapic);
#ifdef UVM_KEPT
		/* KVM takes no other CPUID once a vCPU has run, and client.c gives a keeper only guests that want the same. */
		struct kept_cpu *k = uvm_keep->cpu[vcpuid];

		if (!k->has_cpuid)
#endif
		set_cpuid(vcpuid);
#ifdef UVM_KEPT
		k->has_cpuid = true;
#endif
		v->started = true;
	}
	do {
		if (v->acc.state == SHOWN && take_access(vcpuid)) {
			show_access(v, vme);
			break;
		}
		/* A kick from here on makes KVM_RUN return at once. */
		__atomic_store_n(&run->immediate_exit, 0, __ATOMIC_SEQ_CST);
		inject(vcpuid, vlapic);
		if (vcpu_suspended(suspend)) {
			vm_exit_suspended(the_vm, vcpuid, run->s.regs.regs.rip);
			break;
		}
		if (vcpu_rendezvous_pending(rendezvous)) {
			vm_exit_rendezvous(the_vm, vcpuid, run->s.regs.regs.rip);
			break;
		}
		cr8 = (uint8_t)vlapic_get_cr8(vlapic);
		run->cr8 = cr8;
		run->kvm_dirty_regs = 0;
		if (memcmp(&run->s.regs.regs, &v->regs, sizeof(v->regs)) != 0)
			run->kvm_dirty_regs |= KVM_SYNC_X86_REGS;
		if (memcmp(&run->s.regs.sregs, &v->sregs, sizeof(v->sregs)) != 0)
			run->kvm_dirty_regs |= KVM_SYNC_X86_SREGS;
		if (v->events_changed)
			run->kvm_dirty_regs |= KVM_SYNC_X86_EVENTS;

		if (costs_on) {
			at = now_ns();
			if (v->cost_key != 0)
				add_cost(v->cost_key, at - v->left_at);
		}
		error = ioctl(v->fd, KVM_RUN, 0) < 0 ? errno : 0;
		if (error != 0 && error != EINTR && error != EAGAIN) {
			fprintf(stderr, "kvm: KVM_RUN on vCPU %d: %s\n", vcpuid, strerror(error));
			kvm_vcpu_dump(NULL, vcpuid);
			abort();
		}
		if (error != 0)
			run->exit_reason = KVM_EXIT_INTR;
		if (costs_on) {
			v->left_at = now_ns();
			__atomic_fetch_add(&guest_ns, v->left_at - at, __ATOMIC_RELAXED);
			cost(run, &v->cost_key);
		}
		v->acc.state = NO_ACCESS;
		v->events_changed = v->refused_msr = false;
		v->regs = run->s.regs.regs;
		v->sregs = run->s.regs.sregs;
		v->last_rip = v->regs.rip;
		v->last_exit = run->exit_reason;
		v->exits[run->exit_reason % nitems(v->exits)]++;
		if (run->cr8 != cr8)
			vlapic_set_cr8(vlapic, run->cr8);
		vm_check_for_unpause(the_vm, vcpuid);
	} while (handle_exit(vcpuid, vme));

	v->nextrip = vme->rip + (uint64_t)vme->inst_length;
	return (0);
}

static void
kvm_vcpu_interrupt(int vcpuid)
{
	struct vcpu_kvm *v = &vcpus[vcpuid];

	__atomic_store_n(&v->run->immediate_exit, 1, __ATOMIC_SEQ_CST);
	if (!pthread_equal(v->thread, pthread_self()))
		pthread_kill(v->thread, KICK_SIGNAL);
}

static struct vlapic *
kvm_vlapic_init(void *arg, int vcpuid)
{
	struct vlapic *vlapic = calloc(1, sizeof(*vlapic));

	(void)arg;
	vlapic->vm = the_vm;
	vlapic->vcpuid = vcpuid;
	vlapic->apic_page = (struct LAPIC *)&apic_pages[vcpuid];
	vlapic_init(vlapic);
	return (vlapic);
}

static void
kvm_vlapic_cleanup(void *arg, struct vlapic *vlapic)
{
	(void)arg;
	vlapic_cleanup(vlapic);
	free(vlapic);
}

/* vmm.c knows its hypervisor by this name. */
struct vmm_ops vmm_ops_intel = {
	.init = kvm_init,
	.cleanup = kvm_cleanup,
	.vm_init = kvm_vm_init,
	.vcpu_init = kvm_vcpu_init,
	.vcpu_dump = kvm_vcpu_dump,
	.vmrun = kvm_run_vcpu,
	.vm_cleanup = kvm_vm_cleanup,
	.vcpu_cleanup = kvm_vcpu_cleanup,
	.vmgetreg = kvm_getreg,
	.vmsetreg = kvm_setreg,
	.vmgetdesc = kvm_getdesc,
	.vmsetdesc = kvm_setdesc,
	.vmgetcap = kvm_getcap,
	.vmsetcap = kvm_setcap,
	.vlapic_init = kvm_vlapic_init,
	.vlapic_cleanup = kvm_vlapic_cleanup,
	.vcpu_interrupt = kvm_vcpu_interrupt,
};

