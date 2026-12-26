#include "tk.h"

#define COM1 0x3f8

void *memcpy(void *dst, const void *src, size_t n)
{
	void *d = dst;
	asm volatile("rep movsb" : "+D"(d), "+S"(src), "+c"(n) :: "memory");
	return dst;
}

void *memset(void *dst, int c, size_t n)
{
	void *d = dst;
	asm volatile("rep stosb" : "+D"(d), "+c"(n) : "a"(c) : "memory");
	return dst;
}

int memcmp(const void *a, const void *b, size_t n)
{
	const uint8_t *x = a, *y = b;
	for (; n; n--, x++, y++)
		if (*x != *y)
			return *x - *y;
	return 0;
}

size_t strlen(const char *s)
{
	size_t n = 0;
	while (s[n])
		n++;
	return n;
}

struct out { char *buf; size_t size, used; };

static void put(struct out *o, char c)
{
	if (o->used + 1 < o->size)
		o->buf[o->used++] = c;
}

int vformat(char *buf, size_t size, const char *fmt, va_list ap)
{
	struct out o = { buf, size, 0 };
	for (; *fmt; fmt++) {
		if (*fmt != '%') {
			put(&o, *fmt);
			continue;
		}
		bool zero = false, left = false, wide = false, neg = false;
		int width = 0;
		for (fmt++; *fmt == '0' || *fmt == '-'; fmt++)
			*fmt == '0' ? (zero = true) : (left = true);
		for (; *fmt >= '0' && *fmt <= '9'; fmt++)
			width = width * 10 + *fmt - '0';
		for (; *fmt == 'l' || *fmt == 'z'; fmt++)
			wide = true;
		char tmp[24];
		const char *s = tmp;
		int len = 0;
		if (*fmt == 's') {
			s = va_arg(ap, const char *);
			len = (int)strlen(s);
		} else if (*fmt == 'c') {
			tmp[len++] = (char)va_arg(ap, int);
		} else if (*fmt == '%') {
			tmp[len++] = '%';
		} else {
			unsigned base = *fmt == 'x' || *fmt == 'p' ? 16 : 10;
			uint64_t v;
			if (*fmt == 'p')
				v = (uintptr_t)va_arg(ap, void *);
			else if (*fmt == 'd') {
				int64_t i = wide ? va_arg(ap, int64_t) : va_arg(ap, int);
				neg = i < 0;
				v = neg ? -(uint64_t)i : (uint64_t)i;
			} else
				v = wide ? va_arg(ap, uint64_t) : va_arg(ap, unsigned);
			char *p = tmp + sizeof(tmp);
			do
				*--p = "0123456789abcdef"[v % base];
			while (v /= base);
			if (neg)
				*--p = '-';
			s = p;
			len = (int)(tmp + sizeof(tmp) - p);
		}
		for (int i = len; !left && i < width; i++)
			put(&o, zero ? '0' : ' ');
		for (int i = 0; i < len; i++)
			put(&o, s[i]);
		for (int i = len; left && i < width; i++)
			put(&o, ' ');
	}
	buf[o.used] = 0;
	return (int)o.used;
}

static void serial(const char *s)
{
	static volatile char lock;
	uint64_t flags;
	asm volatile("pushfq; popq %0; cli" : "=r"(flags) :: "memory");
	while (__atomic_test_and_set(&lock, __ATOMIC_ACQUIRE))
		asm volatile("pause");
	for (; *s; s++) {
		for (int i = 0; i < 100000 && !(inb(COM1 + 5) & 0x20); i++)
			asm volatile("pause");
		outb(COM1, (uint8_t)*s);
	}
	__atomic_clear(&lock, __ATOMIC_RELEASE);
	asm volatile("pushq %0; popfq" :: "r"(flags) : "memory", "cc");
}

void printf(const char *fmt, ...)
{
	char buf[512];
	va_list ap;
	va_start(ap, fmt);
	vformat(buf, sizeof(buf), fmt, ap);
	va_end(ap);
	serial(buf);
}

struct multiboot_info {
	uint32_t flags, mem_lower, mem_upper, boot_device, cmdline, mods_count, mods_addr;
	uint32_t syms[4], mmap_length, mmap_addr;
};

#define MULTIBOOT_MAGIC 0x2badb002

static char cmdline[1024];
bool direct_boot;
uint32_t mem_upper_kb;
uint64_t high_memory_start, high_memory_size;

static bool option_at(const char *p, const char *name, char *value, size_t size)
{
	size_t n = strlen(name);
	if (memcmp(p, name, n) || (p[n] && p[n] != ' ' && p[n] != '='))
		return false;
	size_t i = 0;
	if (p[n] == '=')
		for (p += n + 1; *p && *p != ' ' && i + 1 < size; p++)
			value[i++] = *p;
	if (size)
		value[i] = 0;
	return true;
}

bool option(const char *name, char *value, size_t size)
{
	for (const char *p = cmdline; *p; p++)
		if ((p == cmdline || p[-1] == ' ') && option_at(p, name, value, size))
			return true;
	return false;
}

static void boot_info_init(void)
{
	const struct multiboot_info *mbi = (void *)(uintptr_t)boot_info;
	const struct direct_boot_args *args = (void *)(uintptr_t)boot_magic;
	const char *line = "";
	direct_boot = boot_magic != MULTIBOOT_MAGIC;
	if (direct_boot)
		line = args->command_line;
	else if (mbi->flags & 4)
		line = (void *)(uintptr_t)mbi->cmdline;
	for (size_t i = 0; i + 1 < sizeof(cmdline) && (cmdline[i] = line[i]); i++)
		;
	if (!direct_boot && mbi->flags & 1)
		mem_upper_kb = mbi->mem_upper;
	outb(0x70, 0x5b);
	uint32_t units = inb(0x71);
	outb(0x70, 0x5c);
	units |= (uint32_t)inb(0x71) << 8;
	outb(0x70, 0x5d);
	units |= (uint32_t)inb(0x71) << 16;
	if (units != 0xffffff) {
		high_memory_start = 1ull << 32;
		high_memory_size = (uint64_t)units << 16;
	}
	if (direct_boot)
		mem_upper_kb = (uint32_t)((args->physical_memory_size - high_memory_size) >> 10) - 1024;
}

static char note_text[256];

void note(const char *fmt, ...)
{
	va_list ap;
	va_start(ap, fmt);
	vformat(note_text, sizeof(note_text), fmt, ap);
	va_end(ap);
}

extern const struct check checks_start[], checks_end[];
static uint64_t runner_state[8];
static volatile bool runner_active;

struct descriptor_pointer { uint16_t limit; uint64_t base; } __attribute__((packed));
struct gate {
	uint16_t offset0, selector;
	uint8_t ist, type;
	uint16_t offset1;
	uint32_t offset2, zero;
};
struct tss {
	uint32_t reserved0;
	uint64_t rsp[3], reserved1, ist[7], reserved2;
	uint16_t reserved3, iomap;
} __attribute__((packed));

static struct gate idt[256] __attribute__((aligned(16)));
static uint64_t gdt_table[4 + 2 * MAX_CPUS + 2] __attribute__((aligned(16)));
static struct tss tss[MAX_CPUS] __attribute__((aligned(16)));
static uint8_t ist_stack[MAX_CPUS][3][8192] __attribute__((aligned(16)));
volatile uint32_t irqs[MAX_CPUS][256];
void (*volatile irq_hook[256])(struct frame *);
bool level_vector[256];
volatile struct trap trap;
volatile uint64_t trap_resume;

unsigned this_cpu(void)
{
	uint16_t selector;
	asm("str %0" : "=r"(selector));
	return selector ? (selector - 32u) / 16 : 0;
}

void load_cpu_tables(unsigned cpu)
{
	extern const uint64_t gdt[];
	if (cpu == 0) {
		memcpy(gdt_table, gdt, 32);
		gdt_table[USER_DATA / 8] = 0x00cff3000000ffff;
		gdt_table[USER_CODE / 8] = 0x00affb000000ffff;
	}
	uint64_t base = (uintptr_t)&tss[cpu];
	gdt_table[4 + 2 * cpu] = (sizeof(struct tss) - 1) | (base & 0xffffff) << 16 |
	    0x89ull << 40 | (base >> 24 & 0xff) << 56;
	gdt_table[5 + 2 * cpu] = base >> 32;
	for (int i = 0; i < 3; i++)
		tss[cpu].ist[i] = (uintptr_t)ist_stack[cpu][i + 1];
	tss[cpu].rsp[0] = (uintptr_t)ist_stack[cpu][3];
	tss[cpu].iomap = sizeof(struct tss);
	struct descriptor_pointer gdtr = { sizeof(gdt_table) - 1, (uintptr_t)gdt_table };
	struct descriptor_pointer idtr = { sizeof(idt) - 1, (uintptr_t)idt };
	asm volatile("lgdt %0; lidt %1; ltr %w2" :: "m"(gdtr), "m"(idtr), "r"(32 + 16 * cpu));
}

void interrupts_init(void)
{
	for (unsigned v = 0; v < 256; v++) {
		uint64_t h = (uintptr_t)stubs + v * 16;
		idt[v] = (struct gate){ (uint16_t)h, 8, v == 2 ? 1 : v == 8 ? 2 : 0, v == 3 ? 0xee : 0x8e,
		    (uint16_t)(h >> 16), (uint32_t)(h >> 32), 0 };
	}
	load_cpu_tables(0);
}

void interrupt(struct frame *f)
{
	unsigned cpu = this_cpu(), v = (unsigned)f->vector;
	uint64_t cr2 = v == 14 ? read_cr2() : 0;
	irqs[cpu][v]++;
	if (v < 32 && v != 2 && trap_resume && cpu == 0) {
		trap.taken = true;
		trap.vector = (uint8_t)v;
		trap.error = f->error;
		trap.cr2 = cr2;
		trap.rip = f->rip;
		f->rip = trap_resume;
		return;
	}
	if (irq_hook[v])
		irq_hook[v](f);
	else if (v < 32 && v != 2) {
		note("exception %u error %lx rip %lx rsp %lx cr2 %lx cpu %u",
		    v, f->error, f->rip, f->rsp, cr2, cpu);
		if (cpu == 0 && runner_active)
			rewind(runner_state);
		printf("FAIL unexpected-exception %s\n", note_text);
		for (;;)
			asm volatile("cli; hlt");
	}
	if (v >= VEC_PIC && v < VEC_PIC + 16) {
		if (v >= VEC_PIC + 8)
			outb(0xa0, 0x20);
		outb(0x20, 0x20);
	} else if (v >= 32 && v != VEC_SPURIOUS)
		lapic_eoi();
}

uint64_t tsc_khz = 1000000;
const char *tsc_source = "guess";
static uint64_t tsc_start;

uint32_t pm_timer_read(void)
{
	return platform.pm_timer ? inl((uint16_t)platform.pm_timer) & 0xffffff : 0;
}

/* Reads a counter and the TSC at the same moment: again if the host took the
   CPU away in between. */
uint32_t sample(uint32_t (*read)(void), uint64_t *tsc)
{
	uint32_t value = 0;
	uint64_t best = ~0ull;
	*tsc = 0;
	for (int i = 0; i < 5; i++) {
		uint64_t t0 = rdtsc();
		uint32_t v = read();
		uint64_t took = rdtsc() - t0;
		if (took < best) {
			best = took;
			value = v;
			*tsc = t0 + took / 2;
		}
	}
	return value;
}

void time_init(void)
{
	uint32_t a = pm_timer_read(), b = a;
	uint32_t r[4];
	for (int i = 0; i < 1000 && b == a; i++)
		b = pm_timer_read();
	if (platform.pm_timer && b != a) {
		uint64_t t0, t1;
		a = sample(pm_timer_read, &t0);
		do
			b = (sample(pm_timer_read, &t1) - a) & 0xffffff;
		while (b < 3579545 / 50);
		tsc_khz = (t1 - t0) * 35795 / b / 10;
		tsc_source = "pm-timer";
	} else if (cpuid(0x40000000, 0, r), r[0] >= 0x40000010 && r[0] < 0x40010000) {
		cpuid(0x40000010, 0, r);
		if (r[0]) {
			tsc_khz = r[0];
			tsc_source = "cpuid-40000010";
		}
	}
	tsc_start = rdtsc();
}

uint64_t tsc_to_ns(uint64_t cycles)
{
	return cycles / tsc_khz * 1000000 + cycles % tsc_khz * 1000000 / tsc_khz;
}

uint64_t now_ns(void) { return tsc_to_ns(rdtsc() - tsc_start); }

void delay_us(uint64_t us)
{
	uint64_t end = now_ns() + us * 1000;
	while (now_ns() < end)
		asm volatile("pause");
}

bool listed(const char *list, const char *name)
{
	size_t n = strlen(name);
	while (*list) {
		size_t len = 0;
		while (list[len] && list[len] != ',')
			len++;
		if (len && list[len - 1] == '*' ? len - 1 <= n && !memcmp(list, name, len - 1)
		    : len == n && !memcmp(list, name, n))
			return true;
		list += len + (list[len] == ',');
	}
	return false;
}

void kernel_main(void)
{
	static char only[256], skip[256];
	unsigned count[3] = { 0 };

	interrupts_init();
	boot_info_init();
	platform_init();
	if (option("look", NULL, 0))
		look_first();
	time_init();
	lapic_enable();
	pic_init();
	interrupts_quiet();
	sti();
	printf("testkernel hypervisor '%s' cpus %u memory %u KB + %lu KB, tsc %lu kHz (%s), acpi %u\n",
	    platform.hypervisor, platform.cpus, mem_upper_kb + 1024,
	    high_memory_size / 1024, tsc_khz, tsc_source, platform.acpi);

	bool has_only = option("only", only, sizeof(only));
	option("skip", skip, sizeof(skip));
	bool quiet = option("quiet", NULL, 0);
	for (const struct check *c = checks_start; c < checks_end; c++) {
		if ((has_only && !listed(only, c->name)) || listed(skip, c->name))
			continue;
		if (!quiet)
			printf("run %s\n", c->name);
		note_text[0] = 0;
		uint64_t start = now_ns();
		volatile enum result r = FAIL;
		if (checkpoint(runner_state) == 0) {
			runner_active = true;
			r = c->run();
		}
		runner_active = false;
		trap_resume = 0;
		sti();
		uint64_t us = (now_ns() - start) / 1000;
		count[r]++;
		if (!quiet || r == FAIL)
			printf("%s %s %s (%lu us)\n", r == OK ? "ok" : r == SKIP ? "skip" : "FAIL",
			    c->name, note_text, us);
	}
	printf("DONE pass=%u fail=%u skip=%u\n", count[OK], count[FAIL], count[SKIP]);
	if (option("stay", NULL, 0))
		for (;;)
			asm volatile("sti; hlt");
	power_off();
}
