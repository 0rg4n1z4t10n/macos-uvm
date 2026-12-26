#include "tk.h"

/* The VMM decides at reset whether the local APIC is reached over MSRs (x2APIC). */
bool x2apic(void)
{
	static int on = -1;
	if (on < 0)
		on = rdmsr(0x1b) >> 10 & 1;
	return on;
}

uint32_t lapic_read(uint32_t reg)
{
	if (!x2apic())
		return read32(platform.lapic + reg);
	uint32_t value = (uint32_t)rdmsr(0x800 + (reg >> 4));
	return reg == 0x20 ? value << 24 : value;
}

void lapic_write(uint32_t reg, uint32_t value)
{
	if (!x2apic())
		write32(platform.lapic + reg, value);
	else if (reg != 0xd0 && reg != 0xe0)
		wrmsr(0x800 + (reg >> 4), value);
}

void lapic_eoi(void) { lapic_write(0xb0, 0); }

void lapic_enable(void)
{
	bool boot_cpu = rdmsr(0x1b) >> 8 & 1;
	wrmsr(0x1b, (rdmsr(0x1b) & 0xfff) | 1u << 11 | platform.lapic);
	lapic_write(0xe0, 0xffffffff);
	lapic_write(0xd0, 1u << (24 + this_cpu() % 8));
	lapic_write(0x80, 0);
	lapic_write(0x320, 0x10000);
	lapic_write(0x350, 0x10700);
	lapic_write(0x360, boot_cpu ? 0x400 : 0x10400);
	lapic_write(0xf0, 0x100 | VEC_SPURIOUS);
}

void lapic_ipi(uint32_t apic_id, uint32_t low)
{
	uint64_t flags;
	if (x2apic()) {
		wrmsr(0x830, (uint64_t)apic_id << 32 | low);
		return;
	}
	asm volatile("pushfq; popq %0; cli" : "=r"(flags) :: "memory");
	for (int i = 0; i < 1000000 && lapic_read(0x300) & 0x1000; i++)
		asm volatile("pause");
	lapic_write(0x310, apic_id << 24);
	lapic_write(0x300, low);
	asm volatile("pushq %0; popfq" :: "r"(flags) : "memory", "cc");
}

uint32_t ioapic_read(uint32_t reg)
{
	write32(platform.ioapic, reg);
	return read32(platform.ioapic + 0x10);
}

void ioapic_write(uint32_t reg, uint32_t value)
{
	write32(platform.ioapic, reg);
	write32(platform.ioapic + 0x10, value);
}

unsigned ioapic_pins(void) { return (ioapic_read(1) >> 16 & 0xff) + 1; }

void ioapic_route(unsigned pin, unsigned vector, uint32_t apic_id, bool level, bool low)
{
	level_vector[vector] = level;
	ioapic_write(0x11 + 2 * pin, apic_id << 24);
	ioapic_write(0x10 + 2 * pin, vector | (level ? 0x8000u : 0) | (low ? 0x2000u : 0));
}

void ioapic_mask(unsigned pin) { ioapic_write(0x10 + 2 * pin, ioapic_read(0x10 + 2 * pin) | 0x10000); }

void isa_route(unsigned irq, unsigned vector)
{
	ioapic_route(platform.irq_gsi[irq], vector, lapic_read(0x20) >> 24,
	    platform.irq_level[irq], platform.irq_low[irq]);
}

void isa_mask(unsigned irq) { ioapic_mask(platform.irq_gsi[irq]); }

void pic_mask(uint16_t mask)
{
	outb(0x21, (uint8_t)mask);
	outb(0xa1, (uint8_t)(mask >> 8));
}

void pic_init(void)
{
	outb(0x20, 0x11);
	outb(0xa0, 0x11);
	outb(0x21, VEC_PIC);
	outb(0xa1, VEC_PIC + 8);
	outb(0x21, 4);
	outb(0xa1, 2);
	outb(0x21, 1);
	outb(0xa1, 1);
}

void pit_set(unsigned mode, unsigned count)
{
	outb(0x43, (uint8_t)(0x30 | mode << 1));
	outb(0x40, (uint8_t)count);
	outb(0x40, (uint8_t)(count >> 8));
}

/* Mode 0 with the longest count: one more tick at most, 55 ms from now. */
void pit_stop(void) { pit_set(0, 0xffff); }

void timer_start(unsigned vector, bool periodic, uint32_t count)
{
	lapic_write(0x3e0, 0xb);
	lapic_write(0x320, vector | (periodic ? 0x20000 : 0));
	lapic_write(0x380, count);
}

void timer_stop(void)
{
	lapic_write(0x380, 0);
	lapic_write(0x320, 0x10000);
}

/* Halts between interrupts; the local APIC timer ticks along so that a lost
   interrupt ends the wait instead of hanging it. */
bool sleep_until(volatile uint32_t *counter, uint32_t target, unsigned ms)
{
	uint64_t end = now_ns() + ms * NS_PER_MS;
	timer_start(VEC_GUARD, true, 1000000);
	while (*counter < target && now_ns() < end) {
		cli();
		if (*counter < target)
			asm volatile("sti; hlt");
		sti();
	}
	timer_stop();
	return *counter >= target;
}

void interrupts_quiet(void)
{
	pic_mask(0xffff);
	for (unsigned pin = 0; pin < ioapic_pins(); pin++)
		ioapic_mask(pin);
	timer_stop();
	pit_stop();
}
