#include "chips.h"
#include "check.h"
#include <unistd.h>
#include <xhyve/support/atomic.h>

struct vlapic *vm_lapic(struct vm *vm, int cpu) { return (cpu >= 0 && cpu < CHIP_CPUS ? vm->lapic[cpu] : NULL); }
struct vatpic *vm_atpic(struct vm *vm) { return (vm->atpic); }
struct vatpit *vm_atpit(struct vm *vm) { return (vm->atpit); }
struct vhpet *vm_hpet(struct vm *vm) { return (vm->hpet); }
struct vioapic *vm_ioapic(struct vm *vm) { return (vm->ioapic); }
struct vpmtmr *vm_pmtmr(struct vm *vm) { return (vm->pmtmr); }
struct vrtc *vm_rtc(struct vm *vm) { return (vm->rtc); }
struct vm_exit *vm_exitinfo(struct vm *vm, int cpu) { return (&vm->exit[cpu]); }
int vm_apicid2vcpuid(struct vm *vm, int id) { (void)vm; return (id); }
void vcpu_notify_event(struct vm *vm, int cpu, bool lapic) { (void)vm, (void)cpu, (void)lapic; }
int vm_inject_extint(struct vm *vm, int cpu) { (void)cpu; __atomic_store_n(&vm->extint, 1, __ATOMIC_SEQ_CST); return (0); }
int vm_inject_nmi(struct vm *vm, int cpu) { (void)cpu; __atomic_store_n(&vm->nmi, 1, __ATOMIC_SEQ_CST); return (0); }

cpuset_t
vm_active_cpus(struct vm *vm)
{
	cpuset_t s;

	(void)vm;
	CPU_ZERO(&s);
	for (unsigned i = 0; i < CHIP_CPUS; i++)
		CPU_SET(i, &s);
	return (s);
}

void
vm_smp_rendezvous(struct vm *vm, int cpu, cpuset_t dest, vm_rendezvous_func_t f, void *arg)
{
	(void)cpu;
	for (unsigned i = 0; i < CHIP_CPUS; i++)
		if (CPU_ISSET(i, &dest))
			f(vm, (int)i, arg);
}

void
vm_inject_fault(void *arg, int cpu, int vector, int valid, int code)
{
	struct vm *vm = arg;

	(void)cpu, (void)valid, (void)code;
	vm->fault = vector;
}

struct vm *
chips_new(void)
{
	static bool once;
	struct vm *vm = calloc(1, sizeof(*vm));

	if (!once)
		callout_system_init();
	once = true;
	vm->ioapic = vioapic_init(vm);
	vm->hpet = vhpet_init(vm);
	vm->atpic = vatpic_init(vm);
	vm->atpit = vatpit_init(vm);
	vm->pmtmr = vpmtmr_init(vm);
	vm->rtc = vrtc_init(vm);
	for (int i = 0; i < CHIP_CPUS; i++) {
		struct vlapic *l = calloc(1, sizeof(*l));

		l->vm = vm;
		l->vcpuid = i;
		l->apic_page = aligned_alloc(4096, 4096);
		vlapic_init(l);
		vm->lapic[i] = l;
	}
	return (vm);
}

void
chips_free(struct vm *vm)
{
	for (int i = 0; i < CHIP_CPUS; i++)
		vlapic_cleanup(vm->lapic[i]);
	vrtc_cleanup(vm->rtc);
	vpmtmr_cleanup(vm->pmtmr);
	vatpit_cleanup(vm->atpit);
	vatpic_cleanup(vm->atpic);
	vhpet_cleanup(vm->hpet);
	vioapic_cleanup(vm->ioapic);
	for (int i = 0; i < CHIP_CPUS; i++) {
		free(vm->lapic[i]->apic_page);
		free(vm->lapic[i]);
	}
	free(vm);
}

static int
io(struct vm *vm, bool in, int port, int bytes, uint32_t *v)
{
	switch (port) {
	case 0x20: case 0x21: return (vatpic_master_handler(vm, 0, in, port, bytes, v));
	case 0xa0: case 0xa1: return (vatpic_slave_handler(vm, 0, in, port, bytes, v));
	case 0x4d0: case 0x4d1: return (vatpic_elc_handler(vm, 0, in, port, bytes, v));
	case 0x40: case 0x41: case 0x42: case 0x43: return (vatpit_handler(vm, 0, in, port, bytes, v));
	case 0x61: return (vatpit_nmisc_handler(vm, 0, in, port, bytes, v));
	case 0x70: return (vrtc_addr_handler(vm, 0, in, port, bytes, v));
	case 0x71: return (vrtc_data_handler(vm, 0, in, port, bytes, v));
	case 0x408: return (vpmtmr_handler(vm, 0, in, port, bytes, v));
	}
	return (-1);
}

uint32_t
io_in(struct vm *vm, int port, int bytes)
{
	uint32_t v = 0xffffffff;

	(void)io(vm, true, port, bytes, &v);
	return (v);
}

void io_out(struct vm *vm, int port, int bytes, uint32_t v) { (void)io(vm, false, port, bytes, &v); }

uint32_t
lapic_get(struct vm *vm, int cpu, uint32_t off)
{
	uint64_t v = 0;
	bool retu = false;

	(void)lapic_mmio_read(vm, cpu, DEFAULT_APIC_BASE + off, &v, 4, &retu);
	return ((uint32_t)v);
}

void
lapic_put(struct vm *vm, int cpu, uint32_t off, uint32_t v)
{
	bool retu = false;

	(void)lapic_mmio_write(vm, cpu, DEFAULT_APIC_BASE + off, v, 4, &retu);
}

uint64_t
hpet_get(struct vm *vm, uint32_t off, int size)
{
	uint64_t v = 0;

	(void)vhpet_mmio_read(vm, 0, 0xfed00000 + off, &v, size, NULL);
	return (v);
}

void hpet_put(struct vm *vm, uint32_t off, int size, uint64_t v) { (void)vhpet_mmio_write(vm, 0, 0xfed00000 + off, v, size, NULL); }

uint32_t
ioapic_get(struct vm *vm, uint32_t reg)
{
	uint64_t v = 0;

	(void)vioapic_mmio_write(vm, 0, 0xfec00000, reg, 4, NULL);
	(void)vioapic_mmio_read(vm, 0, 0xfec00010, &v, 4, NULL);
	return ((uint32_t)v);
}

void
ioapic_put(struct vm *vm, uint32_t reg, uint32_t v)
{
	(void)vioapic_mmio_write(vm, 0, 0xfec00000, reg, 4, NULL);
	(void)vioapic_mmio_write(vm, 0, 0xfec00010, v, 4, NULL);
}

uint8_t rtc_get(struct vm *vm, uint8_t reg) { io_out(vm, 0x70, 1, reg); return ((uint8_t)io_in(vm, 0x71, 1)); }
void rtc_put(struct vm *vm, uint8_t reg, uint8_t v) { io_out(vm, 0x70, 1, reg); io_out(vm, 0x71, 1, v); }

int
cpu_intr(struct vm *vm, int cpu)
{
	int vec = -1;

	if (cpu == 0 && __atomic_exchange_n(&vm->extint, 0, __ATOMIC_SEQ_CST)) {
		vatpic_pending_intr(vm, &vec);
		vatpic_intr_accepted(vm, vec);
		return (vec);
	}
	if (vlapic_pending_intr(vm->lapic[cpu], &vec) == 0)
		return (-1);
	vlapic_intr_accepted(vm->lapic[cpu], vec);
	return (vec);
}

int
cpu_wait_intr(struct vm *vm, int cpu, int ms)
{
	double end = now_s() + ms / 1000.0;
	int vec;

	while ((vec = cpu_intr(vm, cpu)) < 0 && now_s() < end)
		usleep(50);
	return (vec);
}
