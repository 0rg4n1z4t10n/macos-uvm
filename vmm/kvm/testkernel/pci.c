#include "tk.h"

static void pci_scan(void)
{
	pci_count = 0;
	for (unsigned bus = 0; bus < 256; bus++)
		for (unsigned slot = 0; slot < 32; slot++)
			for (unsigned func = 0; func < 8 && pci_count < 64; func++) {
				struct pci_device *d = &pci_devices[pci_count];
				*d = (struct pci_device){ .bus = (uint8_t)bus, .slot = (uint8_t)slot, .func = (uint8_t)func };
				uint32_t id = pci_read(d, 0, 4);
				if (id == 0xffffffff) {
					if (func == 0)
						break;
					continue;
				}
				d->vendor = (uint16_t)id;
				d->device = (uint16_t)(id >> 16);
				d->subsystem = (uint16_t)pci_read(d, 0x2e, 2);
				d->class_code = pci_read(d, 8, 4) >> 8;
				pci_count++;
				if (func == 0 && !(pci_read(d, 0xe, 1) & 0x80))
					break;
			}
}

/* With decoding off, so that no BAR covers something else while it is sized. */
static void pci_bars(struct pci_device *d)
{
	if (pci_read(d, 0xe, 1) & 0x7f)
		return;
	uint32_t command = pci_read(d, 4, 2);
	pci_write(d, 4, 2, command & ~3u);
	for (unsigned i = 0; i < 6; i++) {
		unsigned reg = 0x10 + 4 * i;
		uint32_t old = pci_read(d, reg, 4);
		pci_write(d, reg, 4, 0xffffffff);
		uint32_t mask = pci_read(d, reg, 4);
		pci_write(d, reg, 4, old);
		if (!mask)
			continue;
		d->bar_io[i] = mask & 1;
		uint32_t bits = mask & (mask & 1 ? 0xfffc : 0xfffffff0);
		d->bar_size[i] = bits & -bits;
		d->bar[i] = old & (old & 1 ? 0xfffffffc : 0xfffffff0);
		if ((mask & 7) == 4 && i < 5) {
			d->bar[i] |= (uint64_t)pci_read(d, reg + 4, 4) << 32;
			i++;
		}
	}
	pci_write(d, 4, 2, command);
}

CHECK(300, pci_enumerate, "pci-enumerate")
{
	outl(0xcf8, 0x80000000);
	REQUIRE(inl(0xcf8) == 0x80000000, "0xcf8 reads %x", inl(0xcf8));
	pci_scan();
	for (unsigned i = 0; i < pci_count; i++) {
		struct pci_device *d = &pci_devices[i];
		pci_bars(d);
		printf("pci %02x:%02x.%x %04x:%04x class %06x irq %u", d->bus, d->slot, d->func,
		    d->vendor, d->device, d->class_code, pci_read(d, 0x3c, 1));
		for (unsigned b = 0; b < 6; b++)
			if (d->bar_size[b])
				printf(" bar%u %s %lx+%x", b, d->bar_io[b] ? "io" : "mem", d->bar[b], d->bar_size[b]);
		if (pci_capability(d, 5))
			printf(" msi");
		if (pci_capability(d, 0x11))
			printf(" msix");
		printf("\n");
	}
	outl(0xcf8, 0);
	note("%u functions", pci_count);
	return pci_count > 0;
}

CHECK(301, pci_widths, "pci-config-widths")
{
	SKIP_IF(!pci_count, "nothing found");
	for (unsigned i = 0; i < pci_count; i++) {
		const struct pci_device *d = &pci_devices[i];
		for (unsigned reg = 0; reg < 0x40; reg += 4) {
			uint32_t v = pci_read(d, reg, 4);
			uint32_t w = pci_read(d, reg, 2) | pci_read(d, reg + 2, 2) << 16;
			uint32_t b = pci_read(d, reg, 1) | pci_read(d, reg + 1, 1) << 8 |
			    pci_read(d, reg + 2, 1) << 16 | pci_read(d, reg + 3, 1) << 24;
			REQUIRE(v == w && v == b, "%02x:%02x.%x+%x: %x %x %x", d->bus, d->slot, d->func, reg, v, w, b);
		}
	}
	const struct pci_device none = { .slot = 30, .func = 7 };
	uint32_t old = pci_read(&pci_devices[0], 0x3c, 1);
	pci_write(&pci_devices[0], 0x3c, 1, 0x5a);
	uint32_t got = pci_read(&pci_devices[0], 0x3c, 1);
	pci_write(&pci_devices[0], 0x3c, 1, old);
	return pci_read(&none, 0, 4) == 0xffffffff && (got == 0x5a || got == old);
}

/* virtio-rng through its legacy registers: DMA, INTx and MSI-X without a driver stack. */
struct vring_desc { uint64_t addr; uint32_t len; uint16_t flags, next; };
static uint8_t ring[16384] __attribute__((aligned(4096)));
static uint8_t entropy[256];

struct rng { uint16_t io, size, sent; struct vring_desc *desc; volatile uint16_t *avail, *used; bool msix; };

static bool rng_start(struct rng *r, struct pci_device *d, int vector)
{
	memset(ring, 0, sizeof(ring));
	*r = (struct rng){ .io = (uint16_t)d->bar[0], .msix = vector >= 0 };
	pci_write(d, 4, 2, (pci_read(d, 4, 2) & ~0x400u) | 7);
	unsigned cap = pci_capability(d, 0x11);
	if (vector >= 0) {
		uint32_t table = pci_read(d, cap + 4, 4);
		uintptr_t entry = (uintptr_t)map_device(d->bar[table & 7] + (table & ~7u));
		pci_write(d, cap + 2, 2, pci_read(d, cap + 2, 2) | 0x8000);
		write32(entry, platform.lapic | (lapic_read(0x20) >> 24) << 12);
		write32(entry + 4, 0);
		write32(entry + 8, (uint32_t)vector);
		write32(entry + 12, 0);
	} else if (cap)
		pci_write(d, cap + 2, 2, pci_read(d, cap + 2, 2) & ~0x8000u);
	outb((uint16_t)(r->io + 0x12), 0);
	outb((uint16_t)(r->io + 0x12), 3);
	outl((uint16_t)(r->io + 4), 0);
	outw((uint16_t)(r->io + 0xe), 0);
	r->size = inw((uint16_t)(r->io + 0xc));
	if (!r->size || r->size > 256)
		return false;
	if (r->msix) {
		outw((uint16_t)(r->io + 0x14), 0xffff);
		outw((uint16_t)(r->io + 0x16), 0);
		if (inw((uint16_t)(r->io + 0x16)) != 0)
			return false;
	}
	r->desc = (void *)ring;
	r->avail = (void *)(ring + 16 * r->size);
	r->used = (void *)(ring + ((16 * r->size + 6 + 2 * r->size + 4095) & ~4095u));
	outl((uint16_t)(r->io + 8), (uint32_t)((uintptr_t)ring >> 12));
	outb((uint16_t)(r->io + 0x12), 7);
	return true;
}

static bool rng_fetch(struct rng *r)
{
	memset(entropy, 0, sizeof(entropy));
	r->desc[0] = (struct vring_desc){ (uintptr_t)entropy, sizeof(entropy), 2, 0 };
	r->avail[2 + r->sent % r->size] = 0;
	__atomic_thread_fence(__ATOMIC_SEQ_CST);
	r->avail[1] = ++r->sent;
	__atomic_thread_fence(__ATOMIC_SEQ_CST);
	outw((uint16_t)(r->io + 0x10), 0);
	return true;
}

static bool random_looking(void)
{
	unsigned bits = 0;
	for (unsigned i = 0; i < sizeof(entropy); i++)
		for (unsigned bit = 0; bit < 8; bit++)
			bits += entropy[i] >> bit & 1;
	return bits > 800 && bits < 1250;
}

static struct rng rng;
static volatile uint32_t rng_isr;
static void on_rng(struct frame *f)
{
	(void)f;
	rng_isr |= inb((uint16_t)(rng.io + 0x13));
}

#define NEED_RNG							\
	struct pci_device *d = pci_find(0x1af4, 0x1005);		\
	SKIP_IF(!d || !d->bar_io[0], "no legacy virtio-rng")

CHECK(310, rng_dma, "virtio-rng-dma")
{
	NEED_RNG;
	REQUIRE(rng_start(&rng, d, -1), "queue size %u", rng.size);
	rng.avail[0] = 1;
	for (unsigned i = 1; i <= 300; i++) {
		rng_fetch(&rng);
		REQUIRE(WAIT_FOR(rng.used[1] == (uint16_t)i, 2000), "request %u: used index %u", i, rng.used[1]);
		REQUIRE(random_looking(), "request %u is not random", i);
	}
	outb((uint16_t)(rng.io + 0x12), 0);
	note("300 requests of 256 bytes, queue of %u", rng.size);
	return OK;
}

CHECK(311, rng_intx, "virtio-rng-intx")
{
	NEED_RNG;
	const unsigned vector = VEC_IOAPIC + 4;
	uint32_t before = irqs[0][vector];
	rng_isr = 0;
	REQUIRE(rng_start(&rng, d, -1), "queue size %u", rng.size);
	irq_hook[vector] = on_rng;
	unsigned pins = ioapic_pins();
	for (unsigned pin = 16; pin < pins; pin++)
		ioapic_route(pin, vector, lapic_read(0x20) >> 24, true, true);
	bool ok = true;
	uint32_t i;
	for (i = 1; ok && i <= 50; i++) {
		rng_fetch(&rng);
		ok = sleep_until(&irqs[0][vector], before + i, 1000);
	}
	delay_us(2000);
	uint32_t got = irqs[0][vector] - before;
	outb((uint16_t)(rng.io + 0x12), 0);
	for (unsigned pin = 16; pin < pins; pin++)
		ioapic_mask(pin);
	irq_hook[vector] = NULL;
	note("%u interrupts for %u requests, isr %x", got, i - 1, rng_isr);
	return ok && got == 50 && (rng_isr & 1);
}

CHECK(312, rng_msix, "virtio-rng-msix")
{
	NEED_RNG;
	SKIP_IF(!pci_capability(d, 0x11), "no MSI-X");
	const unsigned vector = VEC_MSI;
	uint32_t before = irqs[0][vector];
	REQUIRE(rng_start(&rng, d, (int)vector), "queue size %u or its vector refused", rng.size);
	bool ok = true;
	for (uint32_t i = 1; ok && i <= 200; i++) {
		rng_fetch(&rng);
		ok = sleep_until(&irqs[0][vector], before + i, 1000);
	}
	delay_us(2000);
	outb((uint16_t)(rng.io + 0x12), 0);
	unsigned cap = pci_capability(d, 0x11);
	pci_write(d, cap + 2, 2, pci_read(d, cap + 2, 2) & ~0x8000u);
	note("%u interrupts for 200 requests", irqs[0][vector] - before);
	return ok && irqs[0][vector] - before == 200;
}

CHECK(320, port_io, "port-io-forms")
{
	/* CMOS 0x40-0x47 as an index/data pair and the PCI address register, both plain storage. */
	uint8_t old[8], in[8], out[8];
	for (unsigned i = 0; i < 8; i++) {
		outb(0x70, (uint8_t)(0x40 + i));
		old[i] = inb(0x71);
		outb(0x71, in[i] = (uint8_t)(0x31 + 7 * i));
	}
	for (unsigned i = 0; i < 8; i++) {
		outb(0x70, (uint8_t)(0x40 + i));
		out[i] = inb(0x71);
		outb(0x71, old[i]);
	}
	REQUIRE(!memcmp(in, out, 8), "CMOS bytes differ");
	uint32_t value = 0x80001234, got = 0;
	outl(0xcf8, value);
	asm volatile("mov $0xcf8, %%dx; in %%dx, %%eax" : "=a"(got) :: "rdx");
	REQUIRE(got == value, "in dx,eax: %x", got);
	uint64_t wide = ~0ull;
	asm volatile("mov $0xcf8, %%edx; in %%dx, %%eax" : "+a"(wide) :: "rdx");
	REQUIRE(wide == value, "32-bit in leaves rax %lx", wide);
	wide = 0x1122334455667788;
	asm volatile("inb $0x61, %%al" : "+a"(wide));
	REQUIRE(wide >> 8 == 0x11223344556677, "8-bit in leaves rax %lx", wide);
	outl(0xcf8, 0x80000000);
	wide = 0x1122334455667788;
	uint16_t vendor = (uint16_t)pci_devices[0].vendor;
	asm volatile("mov $0xcfc, %%edx; inw %%dx, %%ax" : "+a"(wide) :: "rdx");
	REQUIRE(wide == (0x1122334455660000 | vendor), "16-bit in leaves rax %lx", wide);
	REQUIRE(inb(0x2ff0) == 0xff && inw(0x2ff0) == 0xffff && inl(0x2ff0) == 0xffffffff, "unused port reads %x", inl(0x2ff0));
	outl(0xcf8, 0);
	return OK;
}

CHECK(321, port_string, "port-io-strings")
{
	SKIP_IF(!pci_count, "no PCI");
	const struct pci_device *d = &pci_devices[0];
	uint32_t id = pci_read(d, 0, 4);
	static union { uint32_t l[1200]; uint16_t w[2400]; uint8_t b[4800]; } to;
	outl(0xcf8, 0x80000000u | (uint32_t)d->bus << 16 | (uint32_t)d->slot << 11 | (uint32_t)d->func << 8);
	void *di = to.l;
	uint64_t cx = 1100;
	asm volatile("rep insl" : "+D"(di), "+c"(cx) : "d"(0xcfc) : "memory");
	REQUIRE(cx == 0 && di == to.l + 1100, "rep insl ends with rcx %lu rdi +%lx", cx, (uint8_t *)di - to.b);
	for (unsigned i = 0; i < 1100; i++)
		REQUIRE(to.l[i] == id, "rep insl: element %u is %x, not %x", i, to.l[i], id);
	di = to.w;
	cx = 100;
	asm volatile("rep insw" : "+D"(di), "+c"(cx) : "d"(0xcfe) : "memory");
	for (unsigned i = 0; i < 100; i++)
		REQUIRE(to.w[i] == id >> 16, "rep insw: element %u is %x", i, to.w[i]);
	REQUIRE(cx == 0 && to.l[60] == id, "rep insw wrote too far");
	di = to.b + 100;
	cx = 100;
	asm volatile("std; rep insb; cld" : "+D"(di), "+c"(cx) : "d"(0xcfd) : "memory");
	for (unsigned i = 1; i <= 100; i++)
		REQUIRE(to.b[i] == (uint8_t)(id >> 8), "backward rep insb: element %u is %x", i, to.b[i]);
	REQUIRE(di == to.b && cx == 0, "backward rep insb ends at %ld", (uint8_t *)di - to.b);
	static const uint32_t from[4] = { 0x80000000, 0x80000100, 0x80000200, 0x8000f800 };
	const void *si = from;
	cx = 4;
	asm volatile("rep outsl" : "+S"(si), "+c"(cx) : "d"(0xcf8) : "memory");
	REQUIRE(inl(0xcf8) == from[3] && si == from + 4 && cx == 0, "rep outsl: last value %x, rsi +%lx", inl(0xcf8),
	    (const uint8_t *)si - (const uint8_t *)from);
	si = from;
	asm volatile("outsl" : "+S"(si) : "d"(0xcf8) : "memory");
	REQUIRE(inl(0xcf8) == from[0] && si == from + 1, "outsl: %x", inl(0xcf8));
	cx = 0;
	di = to.b;
	asm volatile("rep insb" : "+D"(di), "+c"(cx) : "d"(0xcfd) : "memory");
	REQUIRE(di == to.b, "rep with rcx 0 moved rdi");
	outl(0xcf8, 0);
	return OK;
}

CHECK(322, port_string_pages, "port-io-string-two-pages")
{
	static uint8_t raw[3 * 4096] __attribute__((aligned(4096)));
	static uint64_t table[512] __attribute__((aligned(4096))), dir[512] __attribute__((aligned(4096)));
	const uintptr_t va = 7ull << 30;
	SKIP_IF(!pci_count, "no PCI");
	const struct pci_device *d = &pci_devices[0];
	uint32_t id = pci_read(d, 0, 4);
	memset(raw, 0x77, sizeof(raw));
	table[0] = (uintptr_t)(raw + 8192) | 3;
	table[1] = (uintptr_t)raw | 3;
	dir[0] = (uintptr_t)table | 3;
	uint64_t saved = pdpt[7];
	pdpt[7] = (uintptr_t)dir | 3;
	void *di = (void *)(va + 4096 - 16);
	uint64_t cx = 8;
	pci_read(d, 0, 4);
	asm volatile("rep insl" : "+D"(di), "+c"(cx) : "d"(0xcfc) : "memory");
	bool ok = true;
	for (unsigned i = 0; i < 4; i++)
		ok = ok && ((uint32_t *)(raw + 8192 + 4096 - 16))[i] == id && ((uint32_t *)raw)[i] == id;
	bool beyond = raw[4096] == 0x77 && raw[16] == 0x77 && raw[8192 + 4096 - 17] == 0x77;
	table[1] = 0;
	invlpg(va + 4096);
	di = (void *)(va + 4096 - 16);
	cx = 8;
	bool taken = TRAP("rep insl", : "+D"(di), "+c"(cx) : "d"(0xcfc) : "r11", "memory");
	pdpt[7] = saved;
	write_cr3(read_cr3());
	outl(0xcf8, 0);
	REQUIRE(ok && beyond, "data over two discontiguous pages is wrong");
	REQUIRE(taken && trap.vector == 14 && trap.cr2 == va + 4096 && trap.error == 2,
	    "missing second page: trap %u vector %u cr2 %lx error %lx", taken, trap.vector, trap.cr2, trap.error);
	note("stopped with %lu of 8 left at +%lx", cx, (uintptr_t)di - va);
	/* KVM starts the whole instruction again, hardware goes on from the fault. */
	return (cx == 4 || cx == 8) && (uintptr_t)di == va + 4096 + 16 - 4 * cx;
}
