/* Runs in 32-bit protected mode between QEMU's multiboot loader and the kernel: fills in what only the running VM
 * knows (memory map, ACPI and SMBIOS tables) and enters the kernel the way boot.efi does. */
#include <stdint.h>

#define PAGE 0x1000ull
#define KERNEL_BASE 0xffffff8000000000ull

struct handover {
	uint32_t entry, boot_args, memory_map, map_size_field, memory_size_field, kaddr, end, runtime_data, runtime_code;
	uint32_t rsdp_fields[2], smbios_fields[2];
};

struct multiboot {
	uint32_t flags, lower, upper, device, cmdline, modules, module, syms[4], mmap_length, mmap;
};

struct e820 {
	uint32_t size;
	uint64_t base, length;
	uint32_t type;
} __attribute__((packed));

struct efi_range {
	uint32_t type, pad;
	uint64_t phys, virt, pages, attr;
};

extern const struct handover handover;

static void
outb(uint16_t port, uint8_t value)
{
	__asm__ volatile ("outb %0, %1" : : "a" (value), "Nd" (port));
}

static uint32_t
find(uint32_t from, const char *signature, uint32_t length)
{
	for (uint32_t p = from; p < 0x100000; p += 16) {
		uint32_t i = 0;
		while (i < length && ((const char *)p)[i] == signature[i]) {
			i++;
		}
		if (i == length) {
			return p;
		}
	}
	return 0;
}

static uint8_t
sum(uint32_t from, uint32_t length)
{
	uint8_t s = 0;

	while (length--) {
		s += *(const uint8_t *)from++;
	}
	return s;
}

/* XNU checksums 36 bytes of the RSDP, but SeaBIOS writes the 20 bytes of ACPI 1.0: make 2.0 tables from them. */
static uint32_t
acpi20(uint32_t rsdp, uint32_t to)
{
	if (rsdp == 0 || *(const uint8_t *)(rsdp + 15) >= 2) {
		return rsdp;
	}
	const uint32_t *rsdt = *(const uint32_t **)(rsdp + 16);
	uint32_t *root = (uint32_t *)to, *xsdt = (uint32_t *)(to + 64), count = (rsdt[1] - 36) / 4;

	for (int i = 0; i < 4; i++) {
		root[i] = ((const uint32_t *)rsdp)[i];
	}
	*(uint8_t *)(to + 15) = 2;
	root[4] = 0;
	root[5] = 36;
	root[6] = (uint32_t)xsdt;
	root[7] = 0;
	root[8] = 0;
	*(uint8_t *)(to + 8) = 0;
	*(uint8_t *)(to + 8) = -sum(to, 20);
	*(uint8_t *)(to + 32) = -sum(to, 36);

	for (int i = 0; i < 9; i++) {
		xsdt[i] = rsdt[i];
	}
	xsdt[0] = 0x54445358;
	xsdt[1] = 36 + 8 * count;
	*(uint8_t *)&xsdt[2] = 1;
	for (uint32_t i = 0; i < count; i++) {
		xsdt[9 + 2 * i] = rsdt[9 + i];
		xsdt[10 + 2 * i] = 0;
	}
	*((uint8_t *)xsdt + 9) = 0;
	*((uint8_t *)xsdt + 9) = -sum((uint32_t)xsdt, xsdt[1]);
	return to;
}

static struct efi_range *
add(struct efi_range *r, uint32_t type, uint64_t from, uint64_t to, uint64_t attr, uint64_t virt)
{
	if (to > from) {
		*r++ = (struct efi_range){ .type = type, .phys = from, .virt = virt, .pages = (to - from) / PAGE, .attr = attr };
	}
	return r;
}

__attribute__((noreturn)) void
stub(const struct multiboot *mb)
{
	const struct handover *h = &handover;
	struct efi_range *first = (struct efi_range *)h->memory_map, *r = first;
	uint64_t total = 0;

	outb(0x21, 0xff);
	outb(0xa1, 0xff);

	uint32_t rsdp = acpi20(find(0xe0000, "RSD PTR ", 8), h->runtime_data + 0x400);
	for (int i = 0; i < 2; i++) {
		*(uint64_t *)h->rsdp_fields[i] = rsdp;
		*(uint64_t *)h->smbios_fields[i] = find(0xf0000, "_SM_", 4);
	}

	for (uint32_t p = mb->mmap; p < mb->mmap + mb->mmap_length; p += ((const struct e820 *)p)->size + 4) {
		const struct e820 *e = (const struct e820 *)p;
		uint64_t from = (e->base + PAGE - 1) & ~(PAGE - 1), to = (e->base + e->length) & ~(PAGE - 1);
		if (e->type != 1) {
			r = add(r, e->type == 3 ? 9 : e->type == 4 ? 10 : 0, e->base & ~(PAGE - 1),
			    (e->base + e->length + PAGE - 1) & ~(PAGE - 1), 0xf, 0);
			continue;
		}
		total += e->length;
		if (from <= h->kaddr && to >= h->end) {
			r = add(r, 7, from, h->kaddr, 0xf, 0);
			r = add(r, 2, h->kaddr, h->runtime_data, 0xf, 0);
			r = add(r, 6, h->runtime_data, h->runtime_code, 0x800000000000000full, KERNEL_BASE | h->runtime_data);
			r = add(r, 5, h->runtime_code, h->end, 0x800000000000000full, KERNEL_BASE | h->runtime_code);
			r = add(r, 7, h->end, to, 0xf, 0);
		} else {
			r = add(r, 7, from, to, 0xf, 0);
		}
	}
	*(uint32_t *)h->map_size_field = (uint32_t)((char *)r - (char *)first);
	*(uint64_t *)h->memory_size_field = (total + (1 << 20) - 1) & ~((1ull << 20) - 1);

	for (const char *c = "UVM-STUB\r\n"; *c; c++) {
		outb(0x3f8, *c);
	}
	__asm__ volatile ("jmp *%1" : : "a" (h->boot_args), "r" (h->entry), "D" (0));
	__builtin_unreachable();
}

__asm__ (
	".section .start, \"ax\"\n"
	".globl start\n"
	"start:\n"
	"	cli\n"
	"	movl $stack_top, %esp\n"
	"	pushl %ebx\n"
	"	pushl $0\n"
	"	jmp stub\n"
	".bss\n"
	".align 16\n"
	".skip 4096\n"
	"stack_top:\n"
	".text\n");
