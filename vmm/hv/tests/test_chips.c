/*
 * The emulated interrupt controllers and timers (vmm/io), driven as an
 * operating system or firmware does.
 */
#include "chips.h"
#include "check.h"
#include <unistd.h>

/* What an operating system does first, and the PIC straight to the CPU. */
static void
pic_init(struct vm *vm)
{
	lapic_put(vm, 0, APIC_OFFSET_SVR, 0x1ff);
	lapic_put(vm, 0, APIC_OFFSET_LINT0_LVT, 0x700);
	io_out(vm, 0x20, 1, 0x11);
	io_out(vm, 0x21, 1, 0x20);
	io_out(vm, 0x21, 1, 4);
	io_out(vm, 0x21, 1, 1);
	io_out(vm, 0xa0, 1, 0x11);
	io_out(vm, 0xa1, 1, 0x28);
	io_out(vm, 0xa1, 1, 2);
	io_out(vm, 0xa1, 1, 1);
}

static void
pit(struct vm *vm, int mode, int count)
{
	io_out(vm, 0x43, 1, (uint32_t)(0x30 | mode << 1));
	io_out(vm, 0x40, 1, count & 0xff);
	io_out(vm, 0x40, 1, (uint32_t)count >> 8);
}

static int
pit_ticks(struct vm *vm, int ms)
{
	double end = now_s() + ms / 1000.0;
	int n = 0;

	do {
		while (cpu_intr(vm, 0) == 0x20) {
			io_out(vm, 0x20, 1, 0x20);
			n++;
		}
		usleep(50);
	} while (now_s() < end);
	return (n);
}

static void
test_pit(void)
{
	struct vm *vm = chips_new();

	pic_init(vm);
	pit(vm, 2, 1193);
	CHECK(pit_ticks(vm, 50) >= 40);
	pit(vm, 0, 2386);
	(void)pit_ticks(vm, 0);
	CHECK(pit_ticks(vm, 20) == 1);
	pit(vm, 3, 1193);
	CHECK(pit_ticks(vm, 50) >= 40);
	/* 0 stands for 65536: 55 ms. */
	pit(vm, 2, 0);
	(void)pit_ticks(vm, 0);
	CHECK(pit_ticks(vm, 40) == 0);
	CHECK(pit_ticks(vm, 30) == 1);
	chips_free(vm);
}

/* Firmware leaves an interrupt untaken or without its EOI behind. */
static void
test_pic_init_again(void)
{
	struct vm *vm = chips_new();

	pic_init(vm);
	lapic_put(vm, 0, APIC_OFFSET_LINT0_LVT, APIC_LVT_M | 0x700);
	vatpic_pulse_irq(vm, 4);
	CHECK(cpu_intr(vm, 0) == -1);
	pic_init(vm);
	vatpic_pulse_irq(vm, 4);
	CHECK(cpu_intr(vm, 0) == 0x24);
	pic_init(vm);
	vatpic_pulse_irq(vm, 4);
	CHECK(cpu_intr(vm, 0) == 0x24);
	chips_free(vm);
}

/* Sizes and modes that the chips don't have. */
static void
test_ports(void)
{
	static const int ports[] = { 0x20, 0x21, 0xa0, 0xa1, 0x4d0, 0x4d1, 0x40, 0x41, 0x42, 0x43, 0x61, 0x70, 0x71, 0x408 };
	struct vm *vm = chips_new();
	uint32_t v;

	for (size_t i = 0; i < sizeof(ports) / sizeof(ports[0]); i++)
		for (int bytes = 1; bytes <= 4; bytes *= 2) {
			CHECK(port_io(vm, true, ports[i], bytes, &v));
			for (v = 0; v < 256; v++)
				CHECK(port_io(vm, false, ports[i], bytes, &v));
		}
	CHECK(io_in(vm, 0x20, 2) == 0xffff);
	chips_free(vm);
}

int
main(void)
{
	setvbuf(stdout, NULL, _IOLBF, 0);
	alarm(60);
	RUN(test_pit());
	RUN(test_ports());
	RUN(test_pic_init_again());
	return (0);
}
