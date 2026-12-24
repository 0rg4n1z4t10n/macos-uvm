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

static void
test_lapic_nonsense(void)
{
	struct vm *vm = chips_new();
	uint64_t v;
	bool retu = false;

	for (uint32_t off = 0; off < 4096; off += 4)
		for (int size = 1; size <= 8; size *= 2) {
			if (size == 4 && off % 16 == 0)
				continue;
			CHECK(lapic_mmio_write(vm, 0, DEFAULT_APIC_BASE + off, ~0ull, size, &retu) == 0);
			CHECK(lapic_mmio_read(vm, 0, DEFAULT_APIC_BASE + off, &v, size, &retu) == 0);
		}
	CHECK(lapic_get(vm, 0, APIC_OFFSET_SVR) == 0xff);
	for (unsigned msr = 0x800; msr < 0xc00; msr++)
		CHECK(lapic_wrmsr(vm, 0, msr, 0, &retu) == 0 && lapic_rdmsr(vm, 0, msr, &v, &retu) == 0);

	/* SMI and INIT to itself, INIT and SIPI to all others, a reserved mode */
	lapic_put(vm, 0, APIC_OFFSET_ICR_HI, 0);
	static const uint32_t icr[] = { 0x4200, 0x4500, 0x44500, 0xc4500, 0xc4608, 0x4300 };
	for (unsigned i = 0; i < sizeof(icr) / sizeof(icr[0]); i++)
		CHECK(lapic_mmio_write(vm, 0, DEFAULT_APIC_BASE + APIC_OFFSET_ICR_LOW, icr[i], 4, &retu) == 0);
	CHECK(!retu);

	for (int i = 0; i < CHIP_CPUS; i++) {
		vlapic_set_x2apic_state(vm, i, X2APIC_ENABLED);
		CHECK(lapic_wrmsr(vm, i, 0x80f, 0x1ff, &retu) == 0);
	}
	CHECK(lapic_wrmsr(vm, 0, 0x830, 0x100000040, &retu) == 0);
	CHECK(cpu_intr(vm, 1) == 0x40);
	CHECK(lapic_wrmsr(vm, 0, 0x830, 0x8000000100000041, &retu) == 0);
	CHECK(cpu_intr(vm, 1) == -1);
	chips_free(vm);
}

static void
test_tsc_deadline(void)
{
	struct vm *vm = chips_new();
	struct vlapic *vlapic = vm_lapic(vm, 0);

	lapic_put(vm, 0, APIC_OFFSET_SVR, 0x1ff);
	vlapic_set_tsc_deadline(vlapic, 5000000, 0);
	CHECK(vlapic_get_tsc_deadline(vlapic) == 0);
	lapic_put(vm, 0, APIC_OFFSET_TIMER_LVT, 0x40050);
	vlapic_set_tsc_deadline(vlapic, 5000000, 4000000);
	CHECK(vlapic_get_tsc_deadline(vlapic) == 5000000);
	CHECK(cpu_wait_intr(vm, 0, 1000) == 0x50);
	CHECK(vlapic_get_tsc_deadline(vlapic) == 0);
	lapic_put(vm, 0, APIC_OFFSET_EOI, 0);
	vlapic_set_tsc_deadline(vlapic, 1, 2);
	CHECK(cpu_wait_intr(vm, 0, 1000) == 0x50);
	lapic_put(vm, 0, APIC_OFFSET_EOI, 0);

	vlapic_set_tsc_deadline(vlapic, 20000000, 0);
	lapic_put(vm, 0, APIC_OFFSET_TIMER_LVT, 0x50);
	usleep(40000);
	CHECK(cpu_intr(vm, 0) == -1);
	CHECK(vlapic_get_tsc_deadline(vlapic) == 0);
	chips_free(vm);
}

/* Dates that make no sense, and a new century while an alarm is set. */
static void
test_rtc(void)
{
	struct vm *vm = chips_new();

	pic_init(vm);
	io_out(vm, 0x21, 1, 0xfb);
	io_out(vm, 0xa1, 1, 0xfe);

	rtc_put(vm, 11, 0x82);
	rtc_put(vm, 8, 0x99);
	rtc_put(vm, 10, 0x26);
	rtc_put(vm, 11, 0x42);
	CHECK(rtc_get(vm, 8) == 0x99);
	CHECK(cpu_wait_intr(vm, 0, 100) == 0x28);
	(void)rtc_get(vm, 12);
	rtc_put(vm, 11, 0x02);

	rtc_put(vm, 11, 0x82);
	rtc_put(vm, 8, 0x12);
	for (int reg = 1; reg <= 5; reg += 2)
		rtc_put(vm, (uint8_t)reg, 0xff);
	rtc_put(vm, 11, 0x22);
	CHECK(rtc_get(vm, 8) >= 1 && rtc_get(vm, 8) <= 0x12);
	rtc_put(vm, 0x32, 0x99);
	rtc_put(vm, 0x32, 0xff);
	usleep(1100000);
	rtc_put(vm, 0x32, 0x20);
	(void)rtc_get(vm, 12);
	io_out(vm, 0xa0, 1, 0x20);
	io_out(vm, 0x20, 1, 0x20);
	(void)cpu_intr(vm, 0);
	(void)rtc_get(vm, 12);
	io_out(vm, 0xa0, 1, 0x20);
	io_out(vm, 0x20, 1, 0x20);
	CHECK(cpu_wait_intr(vm, 0, 1500) == 0x28);
	chips_free(vm);
}

static uint32_t
clock_read(struct vm *vm, int clock)
{
	uint32_t v;

	switch (clock) {
	case 0: return ((uint32_t)hpet_get(vm, 0xf0, 4));
	case 1: return (io_in(vm, 0x408, 4));
	default:
		io_out(vm, 0x43, 1, 0);
		v = io_in(vm, 0x40, 1);
		return (0u - (v | io_in(vm, 0x40, 1) << 8));
	}
}

/* The clocks run at the rate they claim: HPET, ACPI timer, 8254. */
static void
test_clock_rates(void)
{
	static const struct { double hz; int ms; uint32_t mask; } clocks[] = {
		{ 1e7, 300, ~0u }, { 3579545, 300, ~0u }, { 1193182, 50, 0xffff }
	};
	struct vm *vm = chips_new();

	hpet_put(vm, 0x10, 8, 1);
	pit(vm, 2, 0);
	for (int c = 0; c < 3; c++)
		for (int tries = 0;; tries++) {
			double t[4];
			uint32_t a, b;

			t[0] = now_s();
			a = clock_read(vm, c);
			t[1] = now_s();
			usleep((unsigned)clocks[c].ms * 1000);
			t[2] = now_s();
			b = clock_read(vm, c);
			t[3] = now_s();
			if ((t[1] - t[0] > 1e-5 || t[3] - t[2] > 1e-5 || (c == 2 && t[3] - t[0] > 0.0545)) && tries < 20)
				continue;
			CHECK(((b - a) & clocks[c].mask) / clocks[c].hz < (t[3] - t[0]) * 1.00002 + 1e-6);
			CHECK(((b - a) & clocks[c].mask) / clocks[c].hz > (t[2] - t[1]) * 0.99998 - 1e-6);
			break;
		}
	chips_free(vm);
}

/* The timer goes on counting the ticks it has left, at the new rate. */
static void
test_lapic_divisor(void)
{
	struct vm *vm = chips_new();
	double start = now_s();

	lapic_put(vm, 0, APIC_OFFSET_SVR, 0x1ff);
	lapic_put(vm, 0, APIC_OFFSET_TIMER_LVT, 0x50);
	lapic_put(vm, 0, APIC_OFFSET_TIMER_DCR, 0xa);
	lapic_put(vm, 0, APIC_OFFSET_TIMER_ICR, 128 * 1024 * 1024 / 10);
	lapic_put(vm, 0, APIC_OFFSET_TIMER_DCR, 0xb);
	uint32_t left = lapic_get(vm, 0, APIC_OFFSET_TIMER_CCR);
	CHECK(left > 0 && left <= 128 * 1024 * 1024 / 10);
	CHECK(cpu_wait_intr(vm, 0, 5000) == 0x50);
	CHECK(now_s() - start >= 0.099 && now_s() - start < 1);
	CHECK(lapic_get(vm, 0, APIC_OFFSET_TIMER_CCR) == 0);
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
	RUN(test_clock_rates());
	RUN(test_lapic_nonsense());
	RUN(test_tsc_deadline());
	RUN(test_rtc());
	RUN(test_lapic_divisor());
	return (0);
}
