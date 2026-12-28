/*
 * Hypervisor.framework's calls (Hypervisor/Hypervisor.h) on KVM, so that the engine can be tested on Linux.
 *
 * The VM has no in-kernel interrupt controller: like Apple's, it only knows a pending IRQ, and its timer ends a run.
 * EnTSO is remembered but does nothing, so memory order needs a machine that keeps Intel's anyway: QEMU on an Intel one,
 * or QEMU with one thread.
 */
#include <Hypervisor/Hypervisor.h>
#include <mach/mach_time.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/kvm.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

#define KICK_SIGNAL SIGRTMIN
#define MAX_VCPUS 64
#define MAX_SLOTS 512
#define HOST_CALLS 0x1000
#define EC_HVC 0x16
#define EC_DATA_ABORT 0x24
#define CORE(size, field) (KVM_REG_ARM64 | KVM_REG_ARM_CORE | (size) | KVM_REG_ARM_CORE_REG(field))
#define CORE64(field) CORE(KVM_REG_SIZE_U64, field)

struct vcpu {
	int fd;
	pthread_t thread;
	struct kvm_run *run;
	hv_vcpu_exit_t exit;
	uint64_t actlr;
	bool line, masked, timer_high;
};

static int kvm_fd = -1, vm_fd = -1, run_size;
static struct vcpu vcpus[MAX_VCPUS];
static uint64_t vcpu_count;
static struct { uint64_t ipa, size; } slots[MAX_SLOTS];
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

static hv_return_t
failed(const char *what)
{
	fprintf(stderr, "hvf on KVM: %s: %s\n", what, strerror(errno));
	return (HV_ERROR);
}

static hv_return_t
reg(hv_vcpu_t v, uint64_t id, void *value, bool set)
{
	struct kvm_one_reg r = { .id = id, .addr = (uintptr_t)value };
	char what[64];

	if (ioctl(vcpus[v].fd, set ? KVM_SET_ONE_REG : KVM_GET_ONE_REG, &r) == 0)
		return (HV_SUCCESS);
	snprintf(what, sizeof(what), "%s register %#llx", set ? "set" : "get", (unsigned long long)id);
	return (failed(what));
}

hv_vm_config_t
hv_vm_config_create(void)
{
	return (NULL);
}

hv_return_t
hv_vm_config_get_max_ipa_size(uint32_t *bits)
{
	*bits = 40;
	return (HV_SUCCESS);
}

hv_return_t
hv_vm_config_set_ipa_size(hv_vm_config_t config, uint32_t bits)
{
	(void)config;
	return (bits <= 40 ? HV_SUCCESS : HV_ERROR);
}

hv_return_t
hv_vm_config_set_ipa_granule(hv_vm_config_t config, hv_ipa_granule_t granule)
{
	(void)config, (void)granule;
	return (HV_SUCCESS);
}

static void
on_kick(int sig)
{
	(void)sig;
}

hv_return_t
hv_vm_create(hv_vm_config_t config)
{
	struct sigaction sa = { .sa_handler = on_kick };
	struct kvm_smccc_filter f = { .base = 0, .nr_functions = HOST_CALLS, .action = KVM_SMCCC_FILTER_FWD_TO_USER };
	struct kvm_device_attr a = {
		.group = KVM_ARM_VM_SMCCC_CTRL, .attr = KVM_ARM_VM_SMCCC_FILTER, .addr = (uintptr_t)&f,
	};
	struct kvm_arm_counter_offset zero = { 0 };

	(void)config;
	if ((kvm_fd = open("/dev/kvm", O_RDWR | O_CLOEXEC)) < 0)
		return (failed("/dev/kvm"));
	if ((vm_fd = ioctl(kvm_fd, KVM_CREATE_VM, 0)) < 0)
		return (failed("KVM_CREATE_VM"));
	if (ioctl(vm_fd, KVM_SET_DEVICE_ATTR, &a) != 0)
		return (failed("KVM_ARM_VM_SMCCC_FILTER, Linux 6.4 or later"));
	if (ioctl(vm_fd, KVM_ARM_SET_COUNTER_OFFSET, &zero) != 0)
		return (failed("KVM_ARM_SET_COUNTER_OFFSET"));
	run_size = ioctl(kvm_fd, KVM_GET_VCPU_MMAP_SIZE, 0);
	sigaction(KICK_SIGNAL, &sa, NULL);
	return (HV_SUCCESS);
}

static hv_return_t
set_slot(uint32_t slot, void *addr, uint64_t ipa, size_t size, bool readonly)
{
	struct kvm_userspace_memory_region r = {
		.slot = slot, .flags = readonly ? KVM_MEM_READONLY : 0,
		.guest_phys_addr = ipa, .memory_size = size, .userspace_addr = (uintptr_t)addr,
	};

	return (ioctl(vm_fd, KVM_SET_USER_MEMORY_REGION, &r) == 0 ? HV_SUCCESS : failed("KVM_SET_USER_MEMORY_REGION"));
}

hv_return_t
hv_vm_map(void *addr, uint64_t ipa, size_t size, hv_memory_flags_t flags)
{
	hv_return_t error = HV_ERROR;

	pthread_mutex_lock(&lock);
	for (uint32_t i = 0; i < MAX_SLOTS; i++) {
		if (slots[i].size != 0)
			continue;
		if ((error = set_slot(i, addr, ipa, size, (flags & HV_MEMORY_WRITE) == 0)) == HV_SUCCESS)
			slots[i].ipa = ipa, slots[i].size = size;
		break;
	}
	pthread_mutex_unlock(&lock);
	return (error);
}

hv_return_t
hv_vm_unmap(uint64_t ipa, size_t size)
{
	hv_return_t error = HV_ERROR;

	pthread_mutex_lock(&lock);
	for (uint32_t i = 0; i < MAX_SLOTS; i++) {
		if (slots[i].ipa != ipa || slots[i].size != size)
			continue;
		error = set_slot(i, NULL, ipa, 0, false);
		slots[i].size = 0;
		break;
	}
	pthread_mutex_unlock(&lock);
	return (error);
}

hv_return_t
hv_vcpu_create(hv_vcpu_t *vcpu, hv_vcpu_exit_t **exit, hv_vcpu_config_t config)
{
	struct kvm_vcpu_init init;
	struct vcpu *v;

	(void)config;
	pthread_mutex_lock(&lock);
	*vcpu = vcpu_count++;
	pthread_mutex_unlock(&lock);
	if (*vcpu >= MAX_VCPUS)
		return (HV_ERROR);
	v = &vcpus[*vcpu];
	v->thread = pthread_self();
	if ((v->fd = ioctl(vm_fd, KVM_CREATE_VCPU, *vcpu)) < 0)
		return (failed("KVM_CREATE_VCPU"));
	v->run = mmap(NULL, (size_t)run_size, PROT_READ | PROT_WRITE, MAP_SHARED, v->fd, 0);
	if (v->run == MAP_FAILED)
		return (failed("mmap of a vCPU"));
	if (ioctl(vm_fd, KVM_ARM_PREFERRED_TARGET, &init) != 0 || ioctl(v->fd, KVM_ARM_VCPU_INIT, &init) != 0)
		return (failed("KVM_ARM_VCPU_INIT"));
	*exit = &v->exit;
	return (HV_SUCCESS);
}

static void
set_line(hv_vcpu_t vcpu, bool level)
{
	struct vcpu *v = &vcpus[vcpu];
	struct kvm_irq_level l = {
		.irq = KVM_ARM_IRQ_TYPE_CPU << KVM_ARM_IRQ_TYPE_SHIFT | (uint32_t)vcpu << KVM_ARM_IRQ_VCPU_SHIFT | KVM_ARM_IRQ_CPU_IRQ,
		.level = level,
	};

	if (v->line == level)
		return;
	v->line = level;
	if (ioctl(vm_fd, KVM_IRQ_LINE, &l) != 0)
		failed("KVM_IRQ_LINE");
}

static bool
timer_due(hv_vcpu_t vcpu)
{
	uint64_t ctl = 0, cval = 0;

	hv_vcpu_get_sys_reg(vcpu, HV_SYS_REG_CNTV_CTL_EL0, &ctl);
	hv_vcpu_get_sys_reg(vcpu, HV_SYS_REG_CNTV_CVAL_EL0, &cval);
	return ((ctl & 3) == 1 && mach_absolute_time() >= cval);
}

hv_return_t
hv_vcpu_run(hv_vcpu_t vcpu)
{
	struct vcpu *v = &vcpus[vcpu];
	struct kvm_run *run = v->run;
	int error;

	for (;;) {
		if (!v->masked && v->timer_high) {
			v->timer_high = timer_due(vcpu);
			if (v->timer_high) {
				v->masked = true;
				v->exit.reason = HV_EXIT_REASON_VTIMER_ACTIVATED;
				break;
			}
		}
		error = ioctl(v->fd, KVM_RUN, 0) < 0 ? errno : 0;
		v->timer_high = (run->s.regs.device_irq_level & KVM_ARM_DEV_EL1_VTIMER) != 0;
		if (error == EINTR) {
			__atomic_store_n(&run->immediate_exit, 0, __ATOMIC_SEQ_CST);
			v->exit.reason = HV_EXIT_REASON_CANCELED;
			break;
		}
		if (error != 0) {
			errno = error;
			return (failed("KVM_RUN"));
		}
		if (run->exit_reason == KVM_EXIT_HYPERCALL) {
			v->exit = (hv_vcpu_exit_t){ .reason = HV_EXIT_REASON_EXCEPTION, .exception.syndrome = (uint64_t)EC_HVC << 26 };
			break;
		}
		if (run->exit_reason == KVM_EXIT_MMIO) {
			v->exit = (hv_vcpu_exit_t){
				.reason = HV_EXIT_REASON_EXCEPTION, .exception.syndrome = (uint64_t)EC_DATA_ABORT << 26,
				.exception.physical_address = run->mmio.phys_addr,
			};
			break;
		}
		if (run->exit_reason != KVM_EXIT_INTR) {
			fprintf(stderr, "hvf on KVM: exit %u\n", run->exit_reason);
			v->exit.reason = HV_EXIT_REASON_UNKNOWN;
			break;
		}
	}
	set_line(vcpu, false);
	return (HV_SUCCESS);
}

hv_return_t
hv_vcpus_exit(hv_vcpu_t *list, uint32_t count)
{
	for (uint32_t i = 0; i < count; i++) {
		__atomic_store_n(&vcpus[list[i]].run->immediate_exit, 1, __ATOMIC_SEQ_CST);
		pthread_kill(vcpus[list[i]].thread, KICK_SIGNAL);
	}
	return (HV_SUCCESS);
}

static hv_return_t
core_reg(hv_vcpu_t vcpu, hv_reg_t r, uint64_t *value, bool set)
{
	uint32_t word = (uint32_t)*value;
	hv_return_t error;

	if (r <= HV_REG_LR)
		return (reg(vcpu, CORE64(regs.regs[0]) + 2 * (uint64_t)r, value, set));
	if (r == HV_REG_PC)
		return (reg(vcpu, CORE64(regs.pc), value, set));
	if (r == HV_REG_CPSR)
		return (reg(vcpu, CORE64(regs.pstate), value, set));
	error = reg(vcpu, r == HV_REG_FPCR ? CORE(KVM_REG_SIZE_U32, fp_regs.fpcr) : CORE(KVM_REG_SIZE_U32, fp_regs.fpsr), &word, set);
	if (!set)
		*value = word;
	return (error);
}

hv_return_t
hv_vcpu_get_reg(hv_vcpu_t vcpu, hv_reg_t r, uint64_t *value)
{
	return (core_reg(vcpu, r, value, false));
}

hv_return_t
hv_vcpu_set_reg(hv_vcpu_t vcpu, hv_reg_t r, uint64_t value)
{
	return (core_reg(vcpu, r, &value, true));
}

hv_return_t
hv_vcpu_get_simd_fp_reg(hv_vcpu_t vcpu, hv_simd_fp_reg_t r, hv_simd_fp_uchar16_t *value)
{
	return (reg(vcpu, CORE(KVM_REG_SIZE_U128, fp_regs.vregs[0]) + 4 * (uint64_t)r, value, false));
}

hv_return_t
hv_vcpu_set_simd_fp_reg(hv_vcpu_t vcpu, hv_simd_fp_reg_t r, hv_simd_fp_uchar16_t value)
{
	return (reg(vcpu, CORE(KVM_REG_SIZE_U128, fp_regs.vregs[0]) + 4 * (uint64_t)r, &value, true));
}

static hv_return_t
sys_reg(hv_vcpu_t vcpu, hv_sys_reg_t r, uint64_t *value, bool set)
{
	if (r == HV_SYS_REG_ACTLR_EL1) {
		if (set)
			vcpus[vcpu].actlr = *value;
		*value = vcpus[vcpu].actlr;
		return (HV_SUCCESS);
	}
	if (r == HV_SYS_REG_SP_EL1)
		return (reg(vcpu, CORE64(sp_el1), value, set));
	if (r == HV_SYS_REG_ELR_EL1)
		return (reg(vcpu, CORE64(elr_el1), value, set));
	if (r == HV_SYS_REG_CNTV_CVAL_EL0)
		return (reg(vcpu, KVM_REG_ARM_TIMER_CVAL, value, set));
	return (reg(vcpu, KVM_REG_ARM64 | KVM_REG_SIZE_U64 | KVM_REG_ARM64_SYSREG | r, value, set));
}

hv_return_t
hv_vcpu_get_sys_reg(hv_vcpu_t vcpu, hv_sys_reg_t r, uint64_t *value)
{
	return (sys_reg(vcpu, r, value, false));
}

hv_return_t
hv_vcpu_set_sys_reg(hv_vcpu_t vcpu, hv_sys_reg_t r, uint64_t value)
{
	return (sys_reg(vcpu, r, &value, true));
}

hv_return_t
hv_vcpu_set_pending_interrupt(hv_vcpu_t vcpu, hv_interrupt_type_t type, bool pending)
{
	if (type != HV_INTERRUPT_TYPE_IRQ)
		return (HV_ERROR);
	set_line(vcpu, pending);
	return (HV_SUCCESS);
}

hv_return_t
hv_vcpu_get_vtimer_offset(hv_vcpu_t vcpu, uint64_t *offset)
{
	(void)vcpu;
	*offset = 0;
	return (HV_SUCCESS);
}

hv_return_t
hv_vcpu_set_vtimer_offset(hv_vcpu_t vcpu, uint64_t offset)
{
	(void)vcpu;
	return (offset == 0 ? HV_SUCCESS : HV_ERROR);
}

hv_return_t
hv_vcpu_set_vtimer_mask(hv_vcpu_t vcpu, bool masked)
{
	vcpus[vcpu].masked = masked;
	if (!masked)
		vcpus[vcpu].timer_high = true;
	return (HV_SUCCESS);
}
