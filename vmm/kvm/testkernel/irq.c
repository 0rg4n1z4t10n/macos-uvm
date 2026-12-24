#include "tk.h"

#define TIMER_COUNT 200000

static uint64_t timer_ns_per_count_x1000;

CHECK(210, lapic_registers, "lapic-registers")
{
	uint32_t version = lapic_read(0x30);
	lapic_write(0x80, 0x20);
	REQUIRE(lapic_read(0x80) == 0x20, "tpr %x", lapic_read(0x80));
	REQUIRE(read_cr8() == 2, "cr8 %lx after tpr 20", read_cr8());
	write_cr8(3);
	REQUIRE(lapic_read(0x80) == 0x30, "tpr %x after cr8 3", lapic_read(0x80));
	REQUIRE(lapic_read(0xa0) == 0x30, "ppr %x with tpr 30", lapic_read(0xa0));
	write_cr8(0);
	note("version %x id %x", version, lapic_read(0x20));
	return (version & 0xf0) == 0x10;
}

static uint32_t timer_count(void) { return lapic_read(0x390); }

CHECK(211, timer_oneshot, "timer-oneshot")
{
	uint32_t before = irqs[0][VEC_TIMER];
	uint64_t t0, t1;
	timer_start(VEC_TIMER, false, 0xffffffff);
	uint32_t first = sample(timer_count, &t0);
	delay_us(20000);
	uint32_t left = sample(timer_count, &t1);
	timer_stop();
	REQUIRE(left && left < first, "current count %x, %x 20 ms later", first, left);
	timer_ns_per_count_x1000 = tsc_to_ns(t1 - t0) * 1000 / (first - left);
	uint32_t count = (uint32_t)(5 * NS_PER_MS * 1000 / timer_ns_per_count_x1000);
	t0 = now_ns();
	timer_start(VEC_TIMER, false, count);
	REQUIRE(WAIT_FOR(irqs[0][VEC_TIMER] > before, 500), "no interrupt, current count %x", lapic_read(0x390));
	uint64_t us = (now_ns() - t0) / 1000;
	delay_us(15000);
	uint32_t got = irqs[0][VEC_TIMER] - before, now = lapic_read(0x390);
	timer_stop();
	uint64_t khz = 1000000000 / timer_ns_per_count_x1000;
	uint32_t r[4];
	cpuid(0x40000000, 0, r);
	if (r[0] >= 0x40000010 && r[0] < 0x40010000) {
		cpuid(0x40000010, 0, r);
		REQUIRE(!r[1] || (khz > r[1] / 100 * 97 && khz < r[1] / 100 * 103),
		    "timer runs at %lu kHz, CPUID 40000010 says %u", khz, r[1]);
	}
	note("%lu kHz, 5 ms took %lu us, %u interrupts", khz, us, got);
	return got == 1 && now == 0 && us >= 4900 && us < 100000;
}

CHECK(212, timer_periodic, "timer-periodic")
{
	SKIP_IF(!timer_ns_per_count_x1000, "one-shot did not run");
	uint32_t before = irqs[0][VEC_TIMER];
	uint32_t count = (uint32_t)(2 * NS_PER_MS * 1000 / timer_ns_per_count_x1000);
	uint64_t t0 = now_ns();
	timer_start(VEC_TIMER, true, count);
	bool all = WAIT_FOR(irqs[0][VEC_TIMER] - before >= 50, 2000);
	uint64_t us = (now_ns() - t0) / 1000;
	timer_stop();
	delay_us(5000);
	uint32_t got = irqs[0][VEC_TIMER] - before;
	delay_us(10000);
	note("%u interrupts, 50 ticks of 2 ms took %lu us", got, us);
	return all && us > 90000 && irqs[0][VEC_TIMER] - before == got;
}

CHECK(213, timer_masked, "timer-masked")
{
	uint32_t before = irqs[0][VEC_TIMER];
	timer_start(VEC_TIMER | 0x10000, false, 1000);
	delay_us(5000);
	uint32_t got = irqs[0][VEC_TIMER] - before;
	timer_stop();
	return got == 0;
}

CHECK(214, tsc_deadline, "timer-tsc-deadline")
{
	uint32_t r[4];
	cpuid(1, 0, r);
	SKIP_IF(!(r[2] >> 24 & 1), "not offered");
	uint32_t before = irqs[0][VEC_TIMER];
	lapic_write(0x320, VEC_TIMER | 0x40000);
	asm volatile("mfence");
	uint64_t t0 = now_ns();
	wrmsr(0x6e0, rdtsc() + 5 * tsc_khz);
	bool got = WAIT_FOR(irqs[0][VEC_TIMER] > before, 500);
	uint64_t us = (now_ns() - t0) / 1000;
	timer_stop();
	note("5 ms took %lu us", us);
	return got && us >= 4900 && rdmsr(0x6e0) == 0;
}

/* The 8254 ticks every 55 ms while a check halts by itself, so that a wake-up
   that never comes is a FAIL and no hang. */
static uint32_t guard_ticks;
void guard_start(void)
{
	guard_ticks = irqs[0][VEC_GUARD_PIT];
	isa_route(0, VEC_GUARD_PIT);
	pit_set(2, 0);
}
void guard_stop(void)
{
	isa_mask(0);
	pit_stop();
}
static bool guard_ran_twice(uint32_t from) { return irqs[0][VEC_GUARD_PIT] - from >= 2; }

CHECK(215, timer_hlt, "sti-hlt-wakeup")
{
	uint32_t before = irqs[0][VEC_TIMER], lost = 0;
	uint64_t t0 = now_ns();
	guard_start();
	for (uint32_t i = 1; i <= 100 && !lost; i++) {
		uint32_t guard = irqs[0][VEC_GUARD_PIT];
		cli();
		timer_start(VEC_TIMER, false, TIMER_COUNT / 4);
		while (irqs[0][VEC_TIMER] - before < i && !guard_ran_twice(guard))
			asm volatile("sti; hlt; cli" ::: "memory");
		if (irqs[0][VEC_TIMER] - before < i)
			lost = i;
		sti();
	}
	uint32_t irr = lapic_read(0x200 + VEC_TIMER / 32 * 16), left = lapic_read(0x390);
	timer_stop();
	guard_stop();
	REQUIRE(!lost, "wake-up %u never came: irr %x, timer at %u, lvt %x", lost, irr, left, lapic_read(0x320));
	note("100 wake-ups in %lu us", (now_ns() - t0) / 1000);
	return irqs[0][VEC_TIMER] - before == 100;
}

CHECK(216, hlt_pending, "sti-hlt-pending")
{
	uint32_t before = irqs[0][VEC_IPI], self = lapic_read(0x20) >> 24, lost = 0;
	uint64_t slowest = 0;
	guard_start();
	for (uint32_t i = 1; i <= 100 && !lost; i++) {
		cli();
		lapic_ipi(self, VEC_IPI);
		uint64_t t0 = now_ns();
		asm volatile("sti; hlt; cli" ::: "memory");
		uint64_t t = now_ns() - t0;
		if (t > slowest)
			slowest = t;
		if (irqs[0][VEC_IPI] - before != i)
			lost = i;
		sti();
	}
	guard_stop();
	REQUIRE(!lost, "hlt number %u returned after %u interrupts", lost, irqs[0][VEC_IPI] - before);
	note("slowest wake-up %lu us", slowest / 1000);
	return slowest < 20 * NS_PER_MS || irqs[0][VEC_GUARD_PIT] == guard_ticks;
}

static volatile uint64_t shadow_rip;
static void on_shadow(struct frame *f) { shadow_rip = f->rip; }

CHECK(217, interrupt_shadow, "interrupt-shadow")
{
	uint64_t after_nop = 0;
	unsigned in_shadow = 0;
	irq_hook[VEC_IPI] = on_shadow;
	for (int i = 0; i < 50; i++) {
		cli();
		shadow_rip = 0;
		lapic_ipi(lapic_read(0x20) >> 24, VEC_IPI);
		delay_us(20);
		if (shadow_rip) {
			irq_hook[VEC_IPI] = NULL;
			sti();
			note("delivered with interrupts off");
			return FAIL;
		}
		asm volatile("lea 1f(%%rip), %0; sti; nop; 1: nop; nop; cli" : "=r"(after_nop) :: "memory");
		if (!shadow_rip || shadow_rip < after_nop)
			in_shadow++;
	}
	irq_hook[VEC_IPI] = NULL;
	sti();
	note("%u of 50 taken before the shadow ended or never (rip %lx, expected %lx)",
	    in_shadow, shadow_rip, after_nop);
	return in_shadow == 0;
}

CHECK(218, mov_ss_shadow, "mov-ss-shadow")
{
	uint16_t ss;
	asm("mov %%ss, %0" : "=r"(ss));
	uint64_t at;
	irq_hook[VEC_IPI] = on_shadow;
	cli();
	shadow_rip = 0;
	lapic_ipi(lapic_read(0x20) >> 24, VEC_IPI);
	asm volatile("lea 1f(%%rip), %0; sti; mov %w1, %%ss; nop; 1: nop; nop" : "=&r"(at) : "r"(ss) : "memory");
	irq_hook[VEC_IPI] = NULL;
	note("rip %lx, after the shadow %lx", shadow_rip, at);
	return shadow_rip != 0;
}

CHECK(219, tpr_mask, "tpr-mask")
{
	uint32_t self = lapic_read(0x20) >> 24, low = irqs[0][VEC_IPI], high = irqs[0][VEC_IPI_HIGH];
	write_cr8(VEC_IPI >> 4);
	lapic_ipi(self, VEC_IPI);
	lapic_ipi(self, VEC_IPI_HIGH);
	delay_us(2000);
	uint32_t low_got = irqs[0][VEC_IPI] - low, high_got = irqs[0][VEC_IPI_HIGH] - high;
	uint32_t irr = lapic_read(0x200 + (VEC_IPI / 32) * 16);
	write_cr8(0);
	bool late = WAIT_FOR(irqs[0][VEC_IPI] - low == 1, 100);
	note("masked %u, higher %u, irr %x, after unmasking %u", low_got, high_got, irr, irqs[0][VEC_IPI] - low);
	REQUIRE(low_got == 0 && high_got == 1 && (irr >> (VEC_IPI % 32) & 1) && late, "%s", "cr8: wrong delivery");
	low = irqs[0][VEC_IPI];
	lapic_write(0x80, VEC_IPI);
	lapic_ipi(self, VEC_IPI);
	delay_us(2000);
	low_got = irqs[0][VEC_IPI] - low;
	lapic_write(0x80, 0);
	late = WAIT_FOR(irqs[0][VEC_IPI] - low == 1, 100);
	note("cr8 and tpr hold vector %x back", VEC_IPI);
	return low_got == 0 && late;
}

CHECK(220, tpr_hlt, "tpr-hlt-unmask")
{
	uint32_t self = lapic_read(0x20) >> 24, before = irqs[0][VEC_IPI], guard = irqs[0][VEC_IPI_HIGH];
	guard_start();
	cli();
	write_cr8(VEC_IPI >> 4);
	lapic_ipi(self, VEC_IPI);
	timer_start(VEC_IPI_HIGH, false, TIMER_COUNT);
	uint64_t end = now_ns() + 200 * NS_PER_MS;
	while (irqs[0][VEC_IPI_HIGH] == guard && now_ns() < end)
		asm volatile("sti; hlt; cli" ::: "memory");
	bool early = irqs[0][VEC_IPI] != before, woke = irqs[0][VEC_IPI_HIGH] != guard;
	timer_stop();
	guard_stop();
	write_cr8(0);
	sti();
	bool late = WAIT_FOR(irqs[0][VEC_IPI] - before == 1, 100);
	note("masked one %s; higher one %s", early ? "came early" : "held during hlt", woke ? "woke hlt" : "lost");
	return !early && late && woke;
}

static volatile unsigned order_seen[4], order_count;
static void on_nested(struct frame *f)
{
	unsigned at = order_count++;
	if (at < 4)
		order_seen[at] = (unsigned)f->vector;
	if (f->vector == VEC_IPI) {
		lapic_ipi(lapic_read(0x20) >> 24, VEC_IPI_HIGH);
		lapic_ipi(lapic_read(0x20) >> 24, VEC_IPI - 0x20);
		sti();
		delay_us(500);
		cli();
	}
}

CHECK(221, nested, "nested-priority")
{
	order_count = 0;
	irq_hook[VEC_IPI] = irq_hook[VEC_IPI_HIGH] = irq_hook[VEC_IPI - 0x20] = on_nested;
	lapic_ipi(lapic_read(0x20) >> 24, VEC_IPI);
	bool all = WAIT_FOR(order_count == 3, 200);
	delay_us(1000);
	irq_hook[VEC_IPI] = irq_hook[VEC_IPI_HIGH] = irq_hook[VEC_IPI - 0x20] = NULL;
	note("order %x %x %x", order_seen[0], order_seen[1], order_seen[2]);
	return all && order_seen[0] == VEC_IPI && order_seen[1] == VEC_IPI_HIGH && order_seen[2] == VEC_IPI - 0x20;
}

CHECK(222, self_shorthand, "self-ipi-shorthand")
{
	uint32_t before = irqs[0][VEC_IPI];
	for (uint32_t i = 1; i <= 1000; i++) {
		lapic_ipi(0, 0x40000 | VEC_IPI);
		REQUIRE(WAIT_FOR(irqs[0][VEC_IPI] - before == i, 100), "%u of %u", irqs[0][VEC_IPI] - before, i);
	}
	note("1000 interrupts");
	return OK;
}

static volatile uint32_t nmi_count;
static void on_nmi(struct frame *f) { (void)f; nmi_count++; }

CHECK(223, nmi_self, "nmi-self")
{
	nmi_count = 0;
	irq_hook[2] = on_nmi;
	cli();
	for (uint32_t i = 1; i <= 20; i++) {
		lapic_ipi(lapic_read(0x20) >> 24, 0x400);
		for (int k = 0; k < 1000 && nmi_count < i; k++)
			delay_us(10);
	}
	sti();
	irq_hook[2] = NULL;
	note("%u of 20 with interrupts off", nmi_count);
	return nmi_count == 20;
}

static enum result pit_ticks(unsigned mode, uint32_t *counter, unsigned want)
{
	uint32_t before = *counter;
	uint64_t t0 = now_ns();
	pit_set(mode, 2386);
	bool all = sleep_until(counter, before + want, 1000);
	uint64_t us = (now_ns() - t0) / 1000;
	uint32_t got = *counter - before;
	note("mode %u: %u of %u ticks of 2 ms in %lu us", mode, got, want, us);
	/* QEMU's IO-APIC takes the PIT's repeated "high" for a new edge. */
	return all && (us > (want - 5) * 2000ull || (platform.tcg && mode == 3));
}

static enum result pit_over_ioapic(unsigned mode)
{
	isa_route(0, VEC_IOAPIC);
	enum result r = pit_ticks(mode, (uint32_t *)&irqs[0][VEC_IOAPIC], 50);
	isa_mask(0);
	pit_stop();
	return r;
}

static enum result pit_over_pic(unsigned mode)
{
	pic_init();
	lapic_write(0x350, 0x700);
	pic_mask(0xfffe);
	enum result r = pit_ticks(mode, (uint32_t *)&irqs[0][VEC_PIC], 50);
	pic_mask(0xffff);
	lapic_write(0x350, 0x10700);
	pit_stop();
	return r;
}

/* KVM forgets an interrupt that user space hands it together with a #GP. */
CHECK(224, msr_fault_interrupts, "interrupts-with-msr-faults")
{
	uint32_t before = irqs[0][VEC_TIMER], faults = 0, last = before;
	uint64_t end = now_ns() + 300 * NS_PER_MS, seen = now_ns();
	timer_start(VEC_TIMER, true, 20000);
	while (now_ns() < end) {
		uint32_t lo = 0, hi = 0;
		faults += TRAP("rdmsr", : "+a"(lo), "+d"(hi) : "c"(0x1234567) : "r11");
		if (irqs[0][VEC_TIMER] != last)
			last = irqs[0][VEC_TIMER], seen = now_ns();
		else if (now_ns() - seen > 100 * NS_PER_MS)
			break;
	}
	timer_stop();
	uint32_t isr = lapic_read(0x100 + VEC_TIMER / 32 * 16);
	note("%u interrupts, %u faults", last - before, faults);
	REQUIRE(!(isr >> VEC_TIMER % 32 & 1), "the timer's interrupt was lost");
	return last - before > 10;
}

CHECK(230, pic_mode2, "pic-pit-mode2") { return pit_over_pic(2); }
CHECK(231, pic_mode3, "pic-pit-mode3") { return pit_over_pic(3); }
CHECK(232, ioapic_mode2, "ioapic-pit-mode2") { return pit_over_ioapic(2); }
CHECK(233, ioapic_mode3, "ioapic-pit-mode3") { return pit_over_ioapic(3); }

CHECK(234, pit_oneshot, "pit-mode0-once")
{
	isa_route(0, VEC_IOAPIC);
	pit_set(0, 60000);
	delay_us(1000);
	uint32_t before = irqs[0][VEC_IOAPIC];
	pit_set(0, 2386);
	bool one = sleep_until(&irqs[0][VEC_IOAPIC], before + 1, 500);
	delay_us(10000);
	uint32_t got = irqs[0][VEC_IOAPIC] - before;
	isa_mask(0);
	pit_stop();
	note("%u interrupts", got);
	return one && got == 1;
}

static uint8_t pic_irr(void)
{
	outb(0x20, 0x0a);
	return inb(0x20);
}

/* Lets a tick arrive while the 8259 is being set up again, as macOS' and
   Linux' timer probes do. The next tick has to come through afterwards. */
CHECK(235, pic_reinit, "pic-reinit-pending")
{
	uint32_t before = irqs[0][VEC_PIC], spurious = irqs[0][VEC_PIC + 7];
	cli();
	pic_init();
	lapic_write(0x350, 0x700);
	pic_mask(0xfffe);
	pit_set(2, 2386);
	WAIT_FOR(pic_irr() & 1, 200);
	uint8_t irr = pic_irr();
	pic_init();
	uint8_t irr_after = pic_irr();
	pic_mask(0xfffe);
	sti();
	bool all = sleep_until(&irqs[0][VEC_PIC], before + 10, 500);
	uint32_t first = irqs[0][VEC_PIC] - before;
	cli();
	pic_init();
	pic_mask(0xffff);
	sti();
	delay_us(5000);
	uint32_t masked = irqs[0][VEC_PIC] - before - first;
	lapic_write(0x350, 0x10700);
	pit_stop();
	note("irr %x, %x after ICW, then %u ticks, %u while masked, %u spurious",
	    irr, irr_after, first, masked, irqs[0][VEC_PIC + 7] - spurious);
	return all && (irr & 1) && masked <= 1;
}

CHECK(236, pic_poll_isr, "pic-in-service")
{
	pic_init();
	pic_mask(0xfffe);
	cli();
	pit_set(2, 2386);
	WAIT_FOR(pic_irr() & 1, 200);
	outb(0x20, 0x0c);
	uint8_t poll = inb(0x20);
	outb(0x20, 0x0b);
	uint8_t isr = inb(0x20);
	outb(0x20, 0x20);
	outb(0x20, 0x0b);
	uint8_t after = inb(0x20);
	pic_mask(0xffff);
	pit_stop();
	sti();
	note("poll %x, in service %x, after EOI %x", poll, isr, after);
	/* A poll is an acknowledge cycle; KVM's 8259 ends the interrupt with it. */
	return poll == 0x80 && (isr == 1 || platform.kvm) && after == 0;
}

static uint8_t cmos(uint8_t reg)
{
	outb(0x70, reg);
	return inb(0x71);
}

static void cmos_set(uint8_t reg, uint8_t value)
{
	outb(0x70, reg);
	outb(0x71, value);
}

static void on_rtc(struct frame *f)
{
	(void)f;
	cmos(0xc);
}

CHECK(237, rtc_irq, "ioapic-rtc-periodic")
{
	uint8_t a = cmos(0xa), b = cmos(0xb);
	uint32_t before = irqs[0][VEC_IOAPIC + 1];
	irq_hook[VEC_IOAPIC + 1] = on_rtc;
	isa_route(8, VEC_IOAPIC + 1);
	cmos_set(0xa, (uint8_t)((a & 0xf0) | 6));
	cmos_set(0xb, b | 0x40);
	cmos(0xc);
	uint64_t t0 = now_ns();
	bool all = sleep_until(&irqs[0][VEC_IOAPIC + 1], before + 100, 1000);
	uint64_t us = (now_ns() - t0) / 1000;
	cmos_set(0xb, b);
	cmos_set(0xa, a);
	cmos(0xc);
	isa_mask(8);
	irq_hook[VEC_IOAPIC + 1] = NULL;
	note("%u of 100 ticks at 1024 Hz in %lu us", irqs[0][VEC_IOAPIC + 1] - before, us);
	return all && us > 80000;
}

CHECK(238, ioapic_registers, "ioapic-registers")
{
	unsigned pins = ioapic_pins();
	uint32_t old_lo = ioapic_read(0x10 + 10), old_hi = ioapic_read(0x11 + 10);
	ioapic_write(0x11 + 10, 0x0f000000);
	ioapic_write(0x10 + 10, 0x1a955);
	uint32_t lo = ioapic_read(0x10 + 10), hi = ioapic_read(0x11 + 10);
	ioapic_write(0x10 + 10, old_lo);
	ioapic_write(0x11 + 10, old_hi);
	note("version %x, %u pins, entry %x %x", ioapic_read(1) & 0xff, pins, hi, lo);
	return pins >= 24 && (lo & 0x1afff) == 0x1a955 && hi == 0x0f000000;
}

CHECK(239, hpet_irq, "hpet-interrupt")
{
	SKIP_IF(!platform.hpet, "no HPET");
	uintptr_t base = platform.hpet_base;
	uint64_t cap = read64(base);
	uint32_t routes = (uint32_t)(read64(base + 0x100) >> 32);
	uint32_t period_ns = (uint32_t)(cap >> 32) / 1000000;
	SKIP_IF(!routes, "timer 0 has no route");
	unsigned pin = 31 - (unsigned)__builtin_clz(routes);
	REQUIRE(pin < ioapic_pins(), "routes %x", routes);
	uint32_t before = irqs[0][VEC_IOAPIC + 2];
	uint32_t old = read32(base + 0x10);
	ioapic_route(pin, VEC_IOAPIC + 2, lapic_read(0x20) >> 24, false, false);
	write32(base + 0x10, 0);
	write64(base + 0xf0, 0);
	write64(base + 0x100, (uint64_t)pin << 9 | 1u << 2 | 1u << 8);
	write64(base + 0x108, 3000000 / (period_ns ? period_ns : 1));
	uint64_t t0 = now_ns();
	write32(base + 0x10, 1);
	bool one = sleep_until(&irqs[0][VEC_IOAPIC + 2], before + 1, 500);
	uint64_t us = (now_ns() - t0) / 1000;
	delay_us(10000);
	uint32_t got = irqs[0][VEC_IOAPIC + 2] - before;
	write64(base + 0x100, 0);
	write32(base + 0x10, old);
	ioapic_mask(pin);
	note("pin %u of %x: %u interrupts, 3 ms took %lu us", pin, routes, got, us);
	return one && got == 1 && us >= 2900;
}
