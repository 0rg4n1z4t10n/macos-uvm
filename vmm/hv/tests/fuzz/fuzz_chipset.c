/*
 * Two CPUs working the interrupt controllers and timers in any order, and
 * taking the interrupts that come of it.
 */
#include "../check.h"
#include "../chips.h"
#include "fuzz.h"
#include <unistd.h>

int
LLVMFuzzerInitialize(int *argc, char ***argv)
{
	(void)argc, (void)argv;
	fuzz_quiet();
	return (0);
}

int
LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	static const uint8_t ports[] = { 0x20, 0x21, 0xa0, 0xa1, 0x40, 0x41, 0x42, 0x43, 0x61, 0x70, 0x71, 0x72, 0x73, 0x70, 0x71, 0x21 };
	struct in in_ = { data, data + size }, *in = &in_;
	struct vm *vm = chips_new();
	bool retu = false;
	uint64_t r;
	uint32_t v;

	if (in8(in) & 1)
		for (int i = 0; i < CHIP_CPUS; i++)
			vlapic_set_x2apic_state(vm, i, X2APIC_ENABLED);
	for (int steps = 0; in_left(in) && steps < 500; steps++) {
		uint8_t op = in8(in);
		int cpu = op >> 7, size_ = 1 << (op >> 5 & 3), port;

		switch (op & 15) {
		case 0:
		case 1:
			port = ports[in8(in) & 15];
			v = in8(in);
			CHECK(port_io(vm, false, port, 1, &v));
			break;
		case 2:
			CHECK(port_io(vm, true, ports[in8(in) & 15], 1, &v));
			break;
		case 3:
			port = in16(in);
			v = in32(in);
			(void)port_io(vm, op & 16, port, size_ == 8 ? 4 : size_, &v);
			break;
		case 4:
			rtc_put(vm, in8(in), in8(in));
			break;
		case 5:
			lapic_put(vm, cpu, (in8(in) & 63) * 16u, in32(in));
			break;
		case 6:
			CHECK(lapic_mmio_write(vm, cpu, DEFAULT_APIC_BASE + (in16(in) & 0xfff), in64(in), size_, &retu) == 0);
			break;
		case 7:
			CHECK(lapic_mmio_read(vm, cpu, DEFAULT_APIC_BASE + (in16(in) & 0xfff), &r, size_, &retu) == 0);
			break;
		case 8:
			CHECK(lapic_wrmsr(vm, cpu, 0x800 + (in16(in) & 0x3ff), in64(in), &retu) == 0);
			CHECK(lapic_rdmsr(vm, cpu, 0x800 + (in16(in) & 0x3ff), &r, &retu) == 0);
			break;
		case 9:
			hpet_put(vm, in8(in) * 4u, op & 16 ? 8 : 4, in64(in));
			break;
		case 10:
			(void)hpet_get(vm, in16(in) & 0x3ff, size_);
			break;
		case 11:
			ioapic_put(vm, in8(in) & 63, in32(in));
			break;
		case 12:
			CHECK(vioapic_mmio_write(vm, cpu, 0xfec00000 + (in8(in) & 0x7f), in32(in), size_, NULL) == 0);
			CHECK(vioapic_mmio_read(vm, cpu, 0xfec00000 + (in8(in) & 0x7f), &r, size_, NULL) == 0);
			break;
		case 13:
			(void)cpu_intr(vm, cpu);
			break;
		case 14:
			(void)cpu_intr(vm, cpu);
			lapic_put(vm, cpu, APIC_OFFSET_EOI, 0);
			break;
		case 15:
			if (op & 16)
				usleep(in8(in) * 4u);
			else if (op & 32)
				CHECK(vatpic_pulse_irq(vm, in8(in) & 15) == 0 && vioapic_pulse_irq(vm, op >> 6) == 0);
			else
				vlapic_set_cr8(vm->lapic[cpu], in8(in));
			break;
		}
		if (retu) {
			retu = false;
			CHECK(vm->exit[cpu].exitcode == VM_EXITCODE_SPINUP_AP && vm->exit[cpu].u.spinup_ap.vcpu < VM_MAXCPU);
		}
	}
	chips_free(vm);
	return (0);
}
