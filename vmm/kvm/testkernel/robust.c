#include "tk.h"

/* Things no guest should do, but that must not take the VMM down. Off unless
   the kernel is started with "robust". */
#define ROBUST SKIP_IF(!option("robust", NULL, 0), "needs the argument robust")

CHECK(950, robust_ahci, "robust-ahci-narrow-write")
{
	ROBUST;
	struct pci_device *d = NULL;
	for (unsigned i = 0; i < pci_count && !d; i++)
		if (pci_devices[i].class_code >> 8 == 0x0106)
			d = &pci_devices[i];
	SKIP_IF(!d || !d->bar[5], "no AHCI controller (pci-enumerate has to run)");
	pci_write(d, 4, 2, pci_read(d, 4, 2) | 6);
	uintptr_t bar = (uintptr_t)map_device(d->bar[5]);
	write8(bar + 8, 0);
	*(volatile uint16_t *)(bar + 0xa) = 0;
	*(volatile uint32_t *)(bar + 0x102) = 0;
	(void)*(volatile uint32_t *)(bar + 1);
	return OK;
}

CHECK(951, robust_pit, "robust-pit-modes")
{
	ROBUST;
	(void)inb(0x43);
	outb(0x43, 0x92);	/* counter 2, low byte only, mode 1 */
	outb(0x42, 0x20);
	outb(0x43, 0xa4);	/* counter 2, high byte only, mode 2 */
	outb(0x42, 0x20);
	(void)inw(0x40);
	outw(0x42, 0x1234);
	return OK;
}

CHECK(952, robust_pic, "robust-pic-modes")
{
	ROBUST;
	outb(0x20, 0x13);	/* single 8259, ICW4 follows */
	outb(0x21, VEC_PIC);
	outb(0x21, 1);
	outb(0x20, 0x10);	/* no ICW4: 8085 mode */
	outb(0x21, VEC_PIC);
	outb(0x21, 4);
	(void)inw(0x20);
	outw(0xa0, 0x2020);
	pic_init();
	pic_mask(0xffff);
	return OK;
}

CHECK(953, robust_mmio, "robust-apic-widths")
{
	ROBUST;
	(void)read8(platform.lapic + 0x20);
	(void)read32(platform.lapic + 0x24);
	(void)read8(platform.ioapic + 0x10);
	write8(platform.ioapic, 1);
	(void)read32(platform.ioapic + 0x40);
	write32(platform.ioapic + 0x20, 0);
	(void)read8(platform.hpet_base);
	write8(platform.hpet_base + 0x108, 1);
	(void)read32(platform.hpet_base + 0x3fc);
	return OK;
}

CHECK(954, robust_hole, "robust-memory-hole")
{
	ROBUST;
	uint32_t v = read32(0xfeb00000 - 0x10000000);
	write32(0xf0800000, 1);
	uint32_t rom = read32(0xfffffff0);
	note("empty address reads %x, reset vector %x", v, rom);
	return OK;
}

CHECK(955, robust_pci, "robust-pci-config")
{
	ROBUST;
	for (unsigned i = 0; i < pci_count; i++)
		for (unsigned reg = 0x40; reg < 0x100; reg++)
			(void)pci_read(&pci_devices[i], reg, 4);
	outl(0xcf8, 0x80fffffc);
	outl(0xcfc, 0x12345678);
	outb(0xcf8, 0x55);
	outw(0xcfa, 0x55);
	(void)inl(0xcfe);
	outl(0xcff, 0);
	outl(0xcf8, 0);
	return OK;
}
