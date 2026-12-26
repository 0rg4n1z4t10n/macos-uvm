#include "tk.h"

/* Does a guest find anything of the one before it in the same VM? "leave" puts a mark into all that a guest can write to and
   ends the VM like that, "look" prints how everything is before this kernel has touched it. ../keep.py compares. */
#define MARK 0x00005ec2e7f1d08bull	/* an address that MSRs take */

uint32_t first_regs[8];
uint64_t first_high_regs[2][8];
uint8_t first_fx[2][512] __attribute__((aligned(16)));

static const uint32_t msrs[] = {
	0x1b, 0x3a, 0x48, 0x8b, 0xfe, 0x174, 0x175, 0x176, 0x179, 0x17a, 0x1a0, 0x1d9, 0x200, 0x201, 0x202, 0x203, 0x250, 0x258,
	0x259, 0x268, 0x269, 0x26a, 0x26b, 0x26c, 0x26d, 0x26e, 0x26f, 0x277, 0x2ff, 0x345, 0x38d, 0x38f, 0x490, 0x560, 0x6e0, 0xd90,
	0xda0, 0xc0000080, 0xc0000081, 0xc0000082, 0xc0000083, 0xc0000084, 0xc0000100, 0xc0000101, 0xc0000102, 0xc0000103,
};
#define MSRS (sizeof(msrs) / sizeof(*msrs))
static bool refused[MSRS];

static bool has_avx(void)
{
	uint32_t r[4];
	cpuid(1, 0, r);
	return (r[2] & 5u << 26) == 5u << 26 && r[2] >> 28 & 1;
}

static void hex(const char *what, unsigned cpu, const void *data, size_t n)
{
	const uint8_t *p = data;
	for (size_t at = 0; at < n; at += 32) {
		printf("look cpu%u %s+%lx", cpu, what, at);
		for (size_t i = at; i < at + 32 && i < n; i++)
			printf("%s%02x", i % 8 ? "" : " ", p[i]);
		printf("\n");
	}
}

#define DR(n) ({ uint64_t v_; asm volatile("mov %%dr" #n ", %0" : "=r"(v_)); v_; })
#define HIGH(n) asm volatile("vextractf128 $1, %%ymm" #n ", %0" : "=m"(high[n]))
#define SET_YMM(n) asm volatile("vbroadcastf128 %0, %%ymm" #n :: "m"(marks))

void look_cpu(unsigned cpu)
{
	hex("r8-r15", cpu, first_high_regs[cpu != 0], sizeof(first_high_regs[0]));
	hex("fx", cpu, first_fx[cpu != 0], 416);
	printf("look cpu%u cr2 %lx dr %lx %lx %lx %lx %lx %lx cr8 %lx\n", cpu, read_cr2(), DR(0), DR(1), DR(2), DR(3), DR(6), DR(7), read_cr8());
	for (unsigned i = 0; i < MSRS; i++) {
		uint32_t lo = 0, hi = 0;
		if (cpu == 0)
			refused[i] = TRAP("rdmsr", : "=a"(lo), "=d"(hi) : "c"(msrs[i]) : "r11");
		if (refused[i])
			continue;
		if (cpu != 0)
			lo = (uint32_t)rdmsr(msrs[i]), hi = (uint32_t)(rdmsr(msrs[i]) >> 32);
		printf("look cpu%u msr %x %08x%08x\n", cpu, msrs[i], hi, lo);
	}
	if (has_avx()) {
		static uint8_t high[16][16] __attribute__((aligned(16)));
		uint32_t lo, hi;
		write_cr4(read_cr4() | 1 << 18);
		asm volatile("xgetbv" : "=a"(lo), "=d"(hi) : "c"(0));
		asm volatile("xsetbv" :: "a"(7), "d"(0), "c"(0));
		HIGH(0); HIGH(1); HIGH(2); HIGH(3); HIGH(4); HIGH(5); HIGH(6); HIGH(7);
		HIGH(8); HIGH(9); HIGH(10); HIGH(11); HIGH(12); HIGH(13); HIGH(14); HIGH(15);
		asm volatile("xsetbv" :: "a"(1), "d"(0), "c"(0));
		printf("look cpu%u xcr0 %x%08x\n", cpu, hi, lo);
		hex("ymm", cpu, high, sizeof(high));
	}
}

static void look_at(const char *what, uint64_t from, uint64_t to)
{
	uint64_t words = 0, sum = 0, marks = 0;
	for (uint64_t a = from; a < to; a += 8) {
		uint64_t v = read64(a);
		if (!v)
			continue;
		words++;
		marks += v == MARK;
		sum = (sum ^ v ^ a) * 0x100000001b3ull;
	}
	printf("look memory %s %lx-%lx: %lu words not zero, %lu of them marks, sum %lx\n", what, from, to, words, marks, sum);
}

static uint64_t after_image(void) { return ((uintptr_t)image_end + 0x20fff) & ~0xfffull; }
static uint64_t low_end(void) { return ((uint64_t)mem_upper_kb + 1024) * 1024; }

static void map_high(void)
{
	for (uint64_t a = high_memory_start; a < high_memory_start + high_memory_size; a += 0x200000)
		(void)map_device(a);
}

static void look_memory(void)
{
	look_at("below 640 KB", 0x1000, 0x9f000);
	look_at("below 1 MB", 0xa0000, 0x100000);
	look_at("low", after_image(), low_end());
	if (high_memory_size) {
		map_high();
		look_at("high", high_memory_start, high_memory_start + high_memory_size);
	}
}

static uint8_t cmos(unsigned reg)
{
	outb(0x70, (uint8_t)reg);
	return inb(0x71);
}

static void each_function(void (*f)(struct pci_device *))
{
	for (unsigned slot = 0; slot < 32; slot++)
		for (unsigned func = 0; func < 8; func++) {
			struct pci_device d = { .slot = (uint8_t)slot, .func = (uint8_t)func };
			uint32_t id = pci_read(&d, 0, 4);
			if (id == 0xffffffff)
				continue;
			d.vendor = (uint16_t)id;
			d.device = (uint16_t)(id >> 16);
			f(&d);
		}
}

static void look_function(struct pci_device *d)
{
	uint32_t config[64], bar = pci_read(d, 0x10, 4), abar = pci_read(d, 0x24, 4);
	for (unsigned i = 0; i < 64; i++)
		config[i] = pci_read(d, 4 * i, 4);
	printf("look device %x.%x:\n", d->slot, d->func);
	hex("config", d->slot, config, sizeof(config));
	if (d->vendor == 0x1af4 && bar & 1) {
		uint16_t io = (uint16_t)(bar & ~3u);
		printf("look virtio features %x %x pfn %x queue %x status %x\n", inl(io), inl(io + 4), inl(io + 8), inw(io + 14), inb(io + 18));
	}
	if (config[2] >> 16 == 0x0106 && abar) {
		uintptr_t a = (uintptr_t)map_device(abar & ~15u);
		uint32_t r[16];
		for (unsigned i = 0; i < 8; i++)
			r[i] = read32(a + 4 * i), r[8 + i] = read32(a + 0x100 + 4 * i);
		hex("ahci", d->slot, r, sizeof(r));
	}
}

static void look_devices(void)
{
	uint32_t r[64];
	uint8_t c[128] = { 0 };
	for (unsigned i = 0; i < 128; i++)
		if (i > 9 && i != 0xa && i != 0xc && i != 0x32)
			c[i] = cmos(i);
	hex("cmos", 0, c, sizeof(c));
	printf("look pic %x %x elcr %x %x\n", inb(0x21), inb(0xa1), inb(0x4d0), inb(0x4d1));
	for (unsigned i = 0; i < 3; i++) {
		outb(0x43, (uint8_t)(0xe0 | 2 << i));
		printf("look pit%u mode %x\n", i, inb((uint16_t)(0x40 + i)) & 0x3f);
	}
	printf("look ports 61 %x 64 %x 92 %x pm1 %x %x cf8 %x\n", inb(0x61) & 0xf, inb(0x64), inb(0x92),
	    inw((uint16_t)(platform.pm1a_event + 2)), inw((uint16_t)platform.pm1a_control), inl(0xcf8));
	printf("look uart %x %x %x %x\n", inb(0x3f9), inb(0x3fb), inb(0x3fc), inb(0x3ff));
	for (unsigned i = 0; i < ioapic_pins(); i++)
		r[2 * i] = ioapic_read(0x10 + 2 * i), r[2 * i + 1] = ioapic_read(0x11 + 2 * i);
	hex("ioapic", 0, r, 8 * ioapic_pins());
	printf("look ioapic id %x\n", ioapic_read(0));
	for (unsigned i = 0; i < 64; i++)
		r[i] = i == 0x39 ? 0 : lapic_read(16 * i);	/* 0x390 counts */
	hex("lapic", 0, r, sizeof(r));
	if (platform.hpet) {
		for (unsigned i = 0; i < 12; i++) {
			unsigned at = i < 4 ? 16 * i : 0x100 + 0x20 * ((i - 4) / 2) + 8 * (i % 2);
			r[2 * i] = at == 0x30 ? 0 : read32(platform.hpet_base + at);
			r[2 * i + 1] = at == 0x30 ? 0 : read32(platform.hpet_base + at + 4);
		}
		hex("hpet", 0, r, 96);
	}
	each_function(look_function);
	outl(0xcf8, 0);
}

void look_first(void)
{
	printf("look start esi %x edi %x ebp %x esp %x ecx %x edx %x cr0 %x flags %x\n", first_regs[0], first_regs[1], first_regs[2],
	    first_regs[3], first_regs[4], first_regs[5], boot_cr0, boot_eflags);
	look_cpu(0);
	look_devices();
	look_memory();
}

static bool takes_mark[MSRS];

/* TSC_AUX and the mask of the flags for syscall have 32 bits. */
static uint64_t msr_mark(uint32_t msr) { return msr == 0xc0000103 || msr == 0xc0000084 ? (uint32_t)MARK : MARK; }

static void find_msrs(void)
{
	for (unsigned i = 0; i < MSRS; i++) {
		uint32_t m = msrs[i], lo = (uint32_t)msr_mark(m), hi = (uint32_t)(msr_mark(m) >> 32);
		if ((m < 0x174 || m > 0x176) && m != 0xc0000102 && m != 0xc0000103 && (m < 0xc0000081 || m > 0xc0000084))
			continue;
		takes_mark[i] = !TRAP("wrmsr", :: "c"(m), "a"(lo), "d"(hi) : "r11");
		printf("MSR %x %s\n", m, takes_mark[i] ? "marked" : "takes no mark");
	}
}

static void leave_cpu(void *end)
{
	static const uint64_t marks[2] __attribute__((aligned(16))) = { MARK, MARK };
	cli();
	for (unsigned i = 0; i < MSRS; i++)
		if (takes_mark[i])
			wrmsr(msrs[i], msr_mark(msrs[i]));
	if (this_cpu() == 0)
		wrmsr(0x277, 0x0007040600010406);
	asm volatile("mov %0, %%dr0; mov %0, %%dr1; mov %0, %%dr2; mov %0, %%dr3; mov %1, %%dr7" :: "r"(MARK), "r"(0x400ull));
	asm volatile("mov %0, %%cr2" :: "r"(MARK));
	asm volatile("fninit; fldl %0; fldl %0; fldl %0; fldl %0; fldl %0; fldl %0; fldl %0; fldl %0" :: "m"(marks));
	if (has_avx()) {
		write_cr4(read_cr4() | 1 << 18);
		asm volatile("xsetbv" :: "a"(7), "d"(0), "c"(0));
		SET_YMM(0); SET_YMM(1); SET_YMM(2); SET_YMM(3); SET_YMM(4); SET_YMM(5); SET_YMM(6); SET_YMM(7);
		SET_YMM(8); SET_YMM(9); SET_YMM(10); SET_YMM(11); SET_YMM(12); SET_YMM(13); SET_YMM(14); SET_YMM(15);
	}
	if (end == NULL)
		return;
	write_cr8(5);
	/* The access that ends the VM, or none, with the mark in all other registers. */
	asm volatile("mov %0, %%rbx; mov %%rbx, %%rcx; mov %%rbx, %%rsi; mov %%rbx, %%rdi; mov %%rbx, %%r8; mov %%rbx, %%r9;"
	    "mov %%rbx, %%r10; mov %%rbx, %%r11; mov %%rbx, %%r12; mov %%rbx, %%r13; mov %%rbx, %%r14; mov %%rbx, %%r15;"
	    "mov %%rbx, %%rbp; test %%edx, %%edx; jz 2f; cmp $1, %%edx; je 3f; cmp $0xcf9, %%edx; je 4f; outw %%ax, %%dx; 2: pause; jmp 2b;"
	    "4: outb %%al, %%dx; jmp 2b;"
	    "3: push $0; push $0; lidt (%%rsp); ud2"
	    :: "r"(MARK), "d"(((uint32_t *)end)[0]), "a"(((uint32_t *)end)[1]) : "memory");
}

static void leave_function(struct pci_device *d)
{
	uint32_t bar = pci_read(d, 0x10, 4);
	if (d->vendor == 0x1af4 && bar & 1) {
		uint16_t io = (uint16_t)(bar & ~3u);
		pci_write(d, 4, 2, 7);
		outb((uint16_t)(io + 18), 0);
		outb((uint16_t)(io + 18), 3);
		outl((uint16_t)(io + 4), 0xffffffff);
		outw((uint16_t)(io + 14), 0);
		outl((uint16_t)(io + 8), 0x1234);
		outb((uint16_t)(io + 18), 7);
	}
	if (d->slot == 31)
		return;
	pci_write(d, 4, 2, 4);
	pci_write(d, 0x3c, 1, 0x5a);
	pci_write(d, 0xc, 2, 0x5a5a);
	for (unsigned reg = 0x10; reg < 0x28; reg += 4)
		pci_write(d, reg, 4, (uint32_t)MARK);
	unsigned msi = pci_capability(d, 5), msix = pci_capability(d, 0x11);
	if (msi)
		for (unsigned i = 4; i < 16; i += 4)
			pci_write(d, msi + i, 4, 0xfee0005a);
	if (msix)
		pci_write(d, msix + 2, 2, 0xc000);
}

static void leave_devices(void)
{
	pit_set(2, 50000);
	outb(0x43, 0xb6), outb(0x42, 0x5a), outb(0x42, 0x5a), outb(0x61, 3);
	for (unsigned i = 1; i < 128; i++)
		if ((i < 0x5b || i > 0x5d) && (i > 0xd || (i < 6 && i % 2)) && i != 0x32)
			outb(0x70, (uint8_t)i), outb(0x71, (uint8_t)(0xd0 ^ i));
	outb(0x70, 0xb), outb(0x71, 0x72);
	outb(0x21, 0x5a), outb(0xa1, 0x5a), outb(0x4d0, 0x20), outb(0x4d1, 0x0c);
	outw((uint16_t)(platform.pm1a_event + 2), 0x120);
	for (unsigned i = 0; i < ioapic_pins(); i++) {
		ioapic_write(0x11 + 2 * i, 0xff000000);
		ioapic_write(0x10 + 2 * i, 0x1a95a);
	}
	ioapic_write(0, 0x0a000000);
	if (platform.hpet) {
		for (unsigned i = 0; i < 3; i++) {
			write32(platform.hpet_base + 0x100 + 0x20 * i, 0x0000004c);
			write32(platform.hpet_base + 0x108 + 0x20 * i, 0x5ec2e7f1);
		}
		write32(platform.hpet_base + 0x10, 1);
	}
	lapic_write(0x320, 0x20000 | VEC_TIMER), lapic_write(0x3e0, 0xb), lapic_write(0x380, 100000);
	lapic_write(0x340, 0x1005a), lapic_write(0x350, 0x1005a), lapic_write(0x370, 0x1005a);
	if (!x2apic())
		lapic_write(0x300, 0x40000 | 0x95), lapic_write(0x300, 0x40000 | 0xe5);
	each_function(leave_function);
	outb(0x3ff, 0x5a);
}

static void leave_memory(uint64_t from, uint64_t to)
{
	uint64_t n = (to - from) / 8;
	asm volatile("rep stosq" : "+D"(from), "+c"(n) : "a"(MARK) : "memory");
}

CHECK(990, leave, "leave-marks")
{
	char how[8] = "", then[8] = "";
	static uint32_t none[2] = { 0, 0 }, triple[2] = { 1, 0 }, off[2], reset[2] = { 0xcf9, 6 };
	SKIP_IF(!option("leave", how, sizeof(how)), "needs the argument leave");
	option("look", then, sizeof(then));
	find_msrs();
	for (unsigned c = 1; c < platform.cpus; c++)
		cpu_run(c, leave_cpu, none);
	delay_us(20000);
	cli();
	leave_memory(0x9000, 0x9f000);
	leave_memory(after_image(), low_end());
	if (high_memory_size) {
		map_high();
		leave_memory(high_memory_start, high_memory_start + high_memory_size);
	}
	leave_devices();
	if (!memcmp(then, "again", 5)) {
		leave_cpu(NULL);
		asm volatile("fxsave %0" : "=m"(first_fx[0]));
		printf("look again\n");
		look_first();
	}
	printf("DONE pass=1 fail=0 skip=0, all marked, ending by %s\n", how[0] ? how : "off");
	off[0] = platform.pm1a_control;
	off[1] = 0x2000 | (platform.bhyve ? 5u : 0) << 10;
	leave_cpu(!memcmp(how, "reset", 5) ? reset : !memcmp(how, "triple", 6) ? triple : !memcmp(how, "hang", 4) ? none : off);
	return FAIL;
}
