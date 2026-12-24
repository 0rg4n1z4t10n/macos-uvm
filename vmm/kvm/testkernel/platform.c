#include "tk.h"

struct platform platform = {
	.ioapic = 0xfec00000, .hpet_base = 0xfed00000, .lapic = 0xfee00000,
};

static uint8_t sum(const uint8_t *p, uint32_t n)
{
	uint8_t s = 0;
	while (n--)
		s = (uint8_t)(s + *p++);
	return s;
}

static uint32_t get32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint16_t get16(const uint8_t *p) { uint16_t v; memcpy(&v, p, 2); return v; }

static const uint8_t *scan(uint32_t from, uint32_t to, const char *sign, uint32_t len)
{
	for (; from < to; from += 16) {
		const uint8_t *p = (void *)(uintptr_t)from;
		if (!memcmp(p, sign, strlen(sign)) && sum(p, len) == 0)
			return p;
	}
	return NULL;
}

static void madt(const uint8_t *t, uint32_t len)
{
	platform.lapic = get32(t + 36);
	for (uint32_t i = 44; i + 2 <= len && t[i + 1] >= 2; i += t[i + 1]) {
		const uint8_t *e = t + i;
		if (e[0] == 0 && (e[4] & 1) && platform.cpus < MAX_CPUS)
			platform.cpu_apic_id[platform.cpus++] = e[3];
		if (e[0] == 1)
			platform.ioapic = get32(e + 4);
		if (e[0] == 2 && e[3] < 16) {
			platform.irq_gsi[e[3]] = get32(e + 4);
			platform.irq_low[e[3]] = (get16(e + 8) & 3) == 3;
			platform.irq_level[e[3]] = (get16(e + 8) >> 2 & 3) == 3;
		}
	}
}

static void acpi_table(const uint8_t *t)
{
	uint32_t len = get32(t + 4);
	if (len < 36 || len > 65536 || sum(t, len))
		return;
	if (!memcmp(t, "APIC", 4))
		madt(t, len);
	if (!memcmp(t, "HPET", 4)) {
		platform.hpet_base = get32(t + 44);
		platform.hpet = true;
	}
	if (!memcmp(t, "FACP", 4)) {
		platform.pm1a_event = get32(t + 56);
		platform.pm1a_control = get32(t + 64);
		platform.pm_timer = get32(t + 76);
		platform.pm_timer32 = get32(t + 112) >> 8 & 1;
		if (len >= 129 && t[116] == 1)
			platform.reset_port = get32(t + 120);
	}
}

static void mp_table(void)
{
	const uint8_t *fp = scan(0xe0000, 0x100000, "_MP_", 16);
	if (!fp)
		return;
	const uint8_t *t = (void *)(uintptr_t)get32(fp + 4);
	const uint8_t *e = t + 44;
	for (unsigned n = get16(t + 34); n; n--) {
		if (e[0] == 0 && (e[3] & 1) && platform.cpus < MAX_CPUS)
			platform.cpu_apic_id[platform.cpus++] = e[1];
		e += e[0] == 0 ? 20 : 8;
	}
}

void platform_init(void)
{
	uint32_t r[4];
	cpuid(1, 0, r);
	if (r[2] >> 31) {
		cpuid(0x40000000, 0, r);
		memcpy(platform.hypervisor, &r[1], 12);
		platform.tcg = !memcmp(platform.hypervisor, "TCG", 3);
		platform.kvm = !memcmp(platform.hypervisor, "KVMKVMKVM", 9);
		platform.bhyve = !memcmp(platform.hypervisor, "bhyve", 5);
	}
	cpuid(0x80000002, 0, r);
	platform.tcg_cpu = !memcmp(r, "QEMU TCG", 8);
	for (unsigned i = 0; i < 16; i++)
		platform.irq_gsi[i] = i;
	platform.irq_gsi[0] = 2;
	if (platform.bhyve) {
		platform.pm_timer = 0x408;
		platform.pm1a_control = 0x404;
		platform.pm1a_event = 0x400;
		platform.hpet = true;
	}
	const uint8_t *rsdp = scan(0xe0000, 0x100000, "RSD PTR ", 20);
	if (rsdp) {
		const uint8_t *rsdt = (void *)(uintptr_t)get32(rsdp + 16);
		uint32_t len = get32(rsdt + 4);
		platform.acpi = sum(rsdt, len) == 0;
		for (uint32_t i = 36; platform.acpi && i + 4 <= len; i += 4)
			acpi_table((void *)(uintptr_t)get32(rsdt + i));
	}
	if (!platform.cpus)
		mp_table();
	if (!platform.cpus)
		platform.cpus = 1;
}

void power_off(void)
{
	cli();
	if (platform.pm1a_control)
		outw((uint16_t)platform.pm1a_control, (uint16_t)(0x2000 | (platform.bhyve ? 5 : 0) << 10));
	delay_us(300000);
	printf("FAIL power-off: still running, resetting\n");
	outb(0xcf9, 0x06);
	delay_us(100000);
	outb(0x64, 0xfe);
	delay_us(100000);
	struct { uint16_t limit; uint64_t base; } __attribute__((packed)) none = { 0, 0 };
	asm volatile("lidt %0; int3" :: "m"(none));
	for (;;)
		asm volatile("hlt");
}

unsigned pci_count;
struct pci_device pci_devices[64];

static void pci_address(const struct pci_device *d, unsigned reg)
{
	outl(0xcf8, 0x80000000u | (uint32_t)d->bus << 16 | (uint32_t)d->slot << 11 |
	    (uint32_t)d->func << 8 | (reg & 0xfc));
}

uint32_t pci_read(const struct pci_device *d, unsigned reg, unsigned size)
{
	pci_address(d, reg);
	uint16_t port = (uint16_t)(0xcfc + (reg & 3));
	return size == 1 ? inb(port) : size == 2 ? inw(port) : inl(port);
}

void pci_write(const struct pci_device *d, unsigned reg, unsigned size, uint32_t value)
{
	pci_address(d, reg);
	uint16_t port = (uint16_t)(0xcfc + (reg & 3));
	if (size == 1)
		outb(port, (uint8_t)value);
	else if (size == 2)
		outw(port, (uint16_t)value);
	else
		outl(port, value);
}

unsigned pci_capability(const struct pci_device *d, uint8_t id)
{
	if (!(pci_read(d, 6, 2) & 0x10))
		return 0;
	unsigned at = pci_read(d, 0x34, 1);
	for (int i = 0; at >= 0x40 && i < 48; i++) {
		if (pci_read(d, at, 1) == id)
			return at;
		at = pci_read(d, at + 1, 1) & 0xfc;
	}
	return 0;
}

struct pci_device *pci_find(uint16_t vendor, uint16_t device)
{
	for (unsigned i = 0; i < pci_count; i++)
		if (pci_devices[i].vendor == vendor && pci_devices[i].device == device)
			return &pci_devices[i];
	return NULL;
}

void *map_device(uint64_t address)
{
	static uint64_t upper[8][512] __attribute__((aligned(4096)));
	static unsigned used;
	if (address < 1ull << 32)
		return (void *)address;
	unsigned top = address >> 39 & 511, mid = address >> 30 & 511, low = address >> 21 & 511;
	uint64_t *table = pml4;
	unsigned index[2] = { top, mid };
	for (int i = 0; i < 2; i++) {
		if (!(table[index[i]] & 1)) {
			if (used == 8)
				return NULL;
			table[index[i]] = (uintptr_t)upper[used++] | 3;
		}
		table = (uint64_t *)(table[index[i]] & 0xffffffffff000);
	}
	uint64_t flags = high_memory_size && address >= high_memory_start &&
	    address < high_memory_start + high_memory_size ? 0x83 : 0x9b;
	table[low] = (address & ~0x1fffffull) | flags;
	if (low < 511)
		table[low + 1] = ((address & ~0x1fffffull) + 0x200000) | flags;
	write_cr3(read_cr3());
	return (void *)address;
}
