#include "tk.h"

CHECK(200, pm_timer, "pm-timer")
{
	SKIP_IF(!platform.pm_timer, "no PM timer");
	uint64_t t0, t1, start = now_ns();
	uint32_t a = sample(pm_timer_read, &t0), top = 0, previous = a;
	while (now_ns() - start < 50 * NS_PER_MS) {
		uint32_t v = pm_timer_read(), step = (v - previous) & 0xffffff;
		REQUIRE(step < 0x800000, "went from %x to %x", previous, v);
		if (step > top)
			top = step;
		previous = v;
	}
	uint32_t ticks = (sample(pm_timer_read, &t1) - a) & 0xffffff;
	uint64_t us = ticks * 1000000ull / 3579545, tsc_us = tsc_to_ns(t1 - t0) / 1000;
	note("%lu us by PM timer, %lu us by TSC, largest step %u ticks", us, tsc_us, top);
	return us > tsc_us * 98 / 100 && us < tsc_us * 102 / 100;
}

static uint32_t hpet_count(void) { return read32(platform.hpet_base + 0xf0); }
static uint32_t pit_count(void)
{
	outb(0x43, 0);
	uint32_t low = inb(0x40);
	return low | (uint32_t)inb(0x40) << 8;
}

CHECK(201, hpet_clock, "hpet-clock")
{
	SKIP_IF(!platform.hpet, "no HPET");
	uint64_t cap = read64(platform.hpet_base);
	uint32_t period = (uint32_t)(cap >> 32);
	REQUIRE(period && period <= 100000000, "capabilities %lx", cap);
	uint32_t old = read32(platform.hpet_base + 0x10);
	write32(platform.hpet_base + 0x10, 0);
	write64(platform.hpet_base + 0xf0, 0);
	uint32_t still = read32(platform.hpet_base + 0xf0);
	delay_us(100);
	REQUIRE(still == 0 && read32(platform.hpet_base + 0xf0) == 0, "runs while disabled");
	write32(platform.hpet_base + 0x10, 1);
	uint64_t t0, t1;
	uint32_t a = sample(hpet_count, &t0);
	delay_us(50000);
	uint32_t b = sample(hpet_count, &t1);
	write32(platform.hpet_base + 0x10, old);
	uint64_t hpet_us = (uint64_t)(b - a) * (period / 1000) / 1000000, tsc_us = tsc_to_ns(t1 - t0) / 1000;
	note("period %u fs, %u timers, %lu us by HPET, %lu us by TSC", period,
	    (unsigned)(cap >> 8 & 31) + 1, hpet_us, tsc_us);
	return hpet_us > tsc_us * 9 / 10 && hpet_us < tsc_us * 11 / 10;
}

CHECK(202, pit_clock, "pit-counter")
{
	pit_set(2, 0xffff);
	delay_us(1000);
	uint64_t t0, t1;
	uint32_t first = sample(pit_count, &t0);
	delay_us(20000);
	uint32_t second = sample(pit_count, &t1);
	pit_stop();
	uint64_t us = ((first + 0xffff - second) % 0xffff) * 1000000ull / 1193182;
	uint64_t tsc_us = tsc_to_ns(t1 - t0) / 1000;
	note("%lu us by PIT, %lu us by TSC", us, tsc_us);
	return us > tsc_us * 9 / 10 && us < tsc_us * 11 / 10;
}

static uint8_t cmos(uint8_t reg)
{
	outb(0x70, reg);
	return inb(0x71);
}

CHECK(203, rtc_clock, "rtc-seconds")
{
	uint8_t start = cmos(0);
	REQUIRE(WAIT_FOR(cmos(0) != start, 1500), "seconds stay at %x", start);
	uint64_t t0 = now_ns();
	uint8_t next = cmos(0);
	REQUIRE(WAIT_FOR(cmos(0) != next, 1500), "seconds stay at %x", next);
	uint64_t ms = (now_ns() - t0) / NS_PER_MS;
	note("one second took %lu ms; 20%02x-%02x-%02x %02x:%02x:%02x", ms, cmos(9), cmos(8), cmos(7),
	    cmos(4), cmos(2), cmos(0));
	return ms > 900 && ms < 1100;
}
