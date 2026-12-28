#include "tk.h"

CHECK(100, entry, "entry-32bit")
{
	note("eax %x cr0 %x eflags %x", boot_magic, boot_cr0, boot_eflags);
	return (direct_boot || boot_magic == 0x2badb002) && (boot_cr0 & 0x80000001) == 1 && !(boot_eflags & 0x20200);
}

CHECK(101, long_mode, "long-mode")
{
	uint64_t efer = rdmsr(0xc0000080);
	uint16_t cs;
	asm("mov %%cs, %0" : "=r"(cs));
	note("efer %lx cr0 %lx cr4 %lx cs %x", efer, read_cr0(), read_cr4(), cs);
	return (efer & 0xd00) == 0xd00 && cs == 8;
}

CHECK(102, a20, "a20")
{
	volatile uint32_t *low = (void *)0x7000, *high = (void *)0x107000;
	uint32_t was = *high;
	*low = 0x11111111;
	*high = 0x22222222;
	uint32_t got = *low;
	*high = was;
	return got == 0x11111111;
}

static enum result pattern(uint64_t from, uint64_t to, uint64_t step)
{
	unsigned pages = 0;
	for (uint64_t a = from; a < to; a += step, pages++) {
		volatile uint64_t *p = map_device(a);
		p[0] = a ^ 0x5a5aa5a5f00dcafe;
		p[511] = ~a;
	}
	for (uint64_t a = from; a < to; a += step) {
		volatile uint64_t *p = map_device(a);
		REQUIRE(p[0] == (a ^ 0x5a5aa5a5f00dcafe) && p[511] == ~a,
		    "%lx holds %lx %lx", a, p[0], p[511]);
	}
	note("%lx-%lx, %u pages", from, to, pages);
	return OK;
}

CHECK(110, memory_low, "memory-low")
{
	uint64_t end = 0x100000 + (uint64_t)mem_upper_kb * 1024;
	SKIP_IF(!mem_upper_kb, "no mem_upper");
	if (end > 0xc0000000)
		end = 0xc0000000;
	uint64_t step = (end - 0x1000000) / 512 & ~0xfffull;
	enum result r = pattern(0x1000000, end, step ? step : 4096);
	return r != OK ? r : pattern(end - 0x10000, end, 4096);
}

CHECK(111, memory_high, "memory-high")
{
	SKIP_IF(!high_memory_size, "no memory above 4 GB");
	return pattern(high_memory_start, high_memory_start + high_memory_size, 0x1000000 + 4096);
}

CHECK(112, cpuid_vendor, "cpuid-vendor")
{
	uint32_t r[4], one[4], brand[12];
	char vendor[13] = { 0 }, text[49] = { 0 };
	cpuid(0, 0, r);
	memcpy(vendor, &r[1], 4);
	memcpy(vendor + 4, &r[3], 4);
	memcpy(vendor + 8, &r[2], 4);
	for (unsigned i = 0; i < 3; i++)
		cpuid(0x80000002 + i, 0, &brand[i * 4]);
	memcpy(text, brand, 48);
	cpuid(1, 0, one);
	note("%s max %x signature %x '%s'", vendor, r[0], one[0], text);
	return r[0] >= 0xd && (one[2] >> 31);
}

CHECK(113, cpuid_hypervisor, "cpuid-hypervisor")
{
	uint32_t r[4], t[4];
	cpuid(0x40000000, 0, r);
	SKIP_IF(r[0] < 0x40000010, "'%s' max leaf %x", platform.hypervisor, r[0]);
	cpuid(0x40000010, 0, t);
	note("'%s' tsc %u kHz, bus %u kHz", platform.hypervisor, t[0], t[1]);
	uint64_t off = t[0] > tsc_khz ? t[0] - tsc_khz : tsc_khz - t[0];
	return t[0] && t[1] && off < tsc_khz / 50;
}

CHECK(114, cpuid_apic_id, "cpuid-apic-id")
{
	uint32_t r[4];
	cpuid(1, 0, r);
	note("cpuid %u lapic %u", r[1] >> 24, lapic_read(0x20) >> 24);
	return r[1] >> 24 == lapic_read(0x20) >> 24;
}

CHECK(115, cpuid_osxsave, "cpuid-osxsave")
{
	uint32_t r[4], d[4];
	cpuid(1, 0, r);
	SKIP_IF(!(r[2] & 1u << 26), "no xsave");
	REQUIRE(!(r[2] & 1u << 27), "osxsave set before cr4");
	write_cr4(read_cr4() | 1u << 18);
	cpuid(1, 0, r);
	REQUIRE(r[2] & 1u << 27, "osxsave not reflected");
	cpuid(0xd, 0, d);
	uint32_t lo, hi;
	asm volatile("xgetbv" : "=a"(lo), "=d"(hi) : "c"(0));
	REQUIRE(lo == 1, "xcr0 %x at start", lo);
	bool avx = (d[0] & 7) == 7;
	asm volatile("xsetbv" :: "a"(avx ? 7 : 3), "d"(0), "c"(0));
	asm volatile("xgetbv" : "=a"(lo), "=d"(hi) : "c"(0));
	uint32_t size[4];
	cpuid(0xd, 0, size);
	note("xcr0 %x of %x, save area %u of %u", lo, d[0], size[1], size[2]);
	bool bad = TRAP("xsetbv", : : "a"(2), "d"(0), "c"(0) : "r11");
	REQUIRE(bad && trap.vector == 13, "xcr0 without x87 accepted");
	return lo == (avx ? 7u : 3u);
}

CHECK(117, fpu_functions, "fpu-functions")
{
	long out[5] = { 0 };

	__asm__ volatile("fninit; fld1; fld1; fpatan; fildq %5; fmulp; fldl2e; fmulp; fistpq %0\n"
	    "	fld1; fld1; fpatan; fadd %%st(0); fsincos; fildq %5; fmulp; fistpq %1; fildq %5; fmulp; fistpq %2\n"
	    "	fld1; fld1; fpatan; fptan; fsubrp; fildq %5; fmulp; fistpq %3\n"
	    "	fld1; fildq %5; fyl2x; fld1; fchs; f2xm1; fmulp; fistpq %4; fninit"
	    : "=m"(out[0]), "=m"(out[1]), "=m"(out[2]), "=m"(out[3]), "=m"(out[4]) : "m"((long){ 1l << 40 }));
	REQUIRE(out[0] == 1245845669302 && out[1] == 0 && out[2] == 1l << 40 && out[3] == 0 && out[4] == -20, "%ld %ld %ld %ld %ld", out[0], out[1], out[2], out[3], out[4]);
	return true;
}

CHECK(118, segment_questions, "segment-questions")
{
	uint32_t cs, ss, access = 0, limit = 0;
	uint8_t code, stack, readable, writable, none;

	__asm__ volatile("mov %%cs, %0; mov %%ss, %1" : "=r"(cs), "=r"(ss));
	__asm__ volatile("lar %2, %0; setz %1" : "+r"(access), "=q"(code) : "r"(cs) : "cc");
	__asm__ volatile("lsl %2, %0; setz %1" : "+r"(limit), "=q"(stack) : "r"(ss) : "cc");
	__asm__ volatile("verw %w1; setz %0" : "=q"(writable) : "r"(cs) : "cc");
	__asm__ volatile("verr %w1; setz %0" : "=q"(readable) : "r"(cs) : "cc");
	__asm__ volatile("lar %1, %1; setz %0" : "=q"(none) : "r"(0xfff8) : "cc");
	REQUIRE(code && (access & 0x209a00) == 0x209a00 && stack && readable && !writable && !none, "cs %x, ss limit %x, %u%u%u%u%u", access, limit, code, stack, readable, writable, none);
	return true;
}

CHECK(116, fpu_state, "fpu-state")
{
	uint32_t r[4];
	cpuid(1, 0, r);
	bool avx = (r[2] >> 28 & 1) && (read_cr4() >> 18 & 1);
	static uint8_t in[16][32] __attribute__((aligned(32))), out[16][32] __attribute__((aligned(32)));
	for (unsigned i = 0; i < 512; i++)
		in[i / 32][i % 32] = (uint8_t)(i * 7 + 3);
#define EACH(X) X(0) X(1) X(2) X(3) X(4) X(5) X(6) X(7) X(8) X(9) X(10) X(11) X(12) X(13) X(14) X(15)
#define LOAD_YMM(n) "vmovdqa " #n "*32(%0), %%ymm" #n "\n\t"
#define SAVE_YMM(n) "vmovdqa %%ymm" #n ", " #n "*32(%0)\n\t"
#define LOAD_XMM(n) "movdqa " #n "*32(%0), %%xmm" #n "\n\t"
#define SAVE_XMM(n) "movdqa %%xmm" #n ", " #n "*32(%0)\n\t"
#define CLOBBER "xmm0", "xmm1", "xmm2", "xmm3", "xmm4", "xmm5", "xmm6", "xmm7", \
	"xmm8", "xmm9", "xmm10", "xmm11", "xmm12", "xmm13", "xmm14", "xmm15"
	if (avx)
		asm volatile(EACH(LOAD_YMM) :: "r"(in) : "memory", CLOBBER);
	else
		asm volatile(EACH(LOAD_XMM) :: "r"(in) : "memory", CLOBBER);
	for (int i = 0; i < 200; i++) {
		asm volatile("in $0x61, %%al; cpuid" : : "a"(1) : "rbx", "rcx", "rdx");
		(void)lapic_read(0x20);
	}
	if (avx)
		asm volatile(EACH(SAVE_YMM) :: "r"(out) : "memory");
	else
		asm volatile(EACH(SAVE_XMM) :: "r"(out) : "memory");
	if (avx)
		asm volatile("vzeroupper");
	unsigned width = avx ? 32 : 16;
	for (unsigned i = 0; i < 16; i++)
		REQUIRE(!memcmp(in[i], out[i], width), "register %u changed", i);
	note("16 registers of %u bytes over 600 exits", width);
	return OK;
}

#define EXPECT_TRAP(taken, vec)						\
	do {								\
		REQUIRE(taken, "no exception");				\
		REQUIRE(trap.vector == (vec), "vector %u", trap.vector); \
	} while (0)

CHECK(120, trap_ud, "trap-ud")
{
	EXPECT_TRAP(TRAP("ud2", ::: "r11"), 6);
	return OK;
}

#define UNMAPPED 0x7000000000ull

CHECK(121, trap_pf, "trap-pf")
{
	uint64_t v = 0;
	EXPECT_TRAP(TRAP("mov (%1), %0", : "+a"(v) : "r"(UNMAPPED + 0x123) : "r11"), 14);
	REQUIRE(trap.cr2 == UNMAPPED + 0x123 && trap.error == 0, "read: cr2 %lx error %lx", trap.cr2, trap.error);
	EXPECT_TRAP(TRAP("mov %0, (%1)", : : "a"(v), "r"(UNMAPPED + 0x4567) : "r11", "memory"), 14);
	REQUIRE(trap.cr2 == UNMAPPED + 0x4567 && trap.error == 2, "write: cr2 %lx error %lx", trap.cr2, trap.error);
	return OK;
}

CHECK(122, trap_gp, "trap-gp-noncanonical")
{
	uint64_t v = 0;
	EXPECT_TRAP(TRAP("mov (%1), %0", : "+a"(v) : "r"(0x8000000000000000) : "r11"), 13);
	return trap.error == 0;
}

CHECK(123, trap_gp_msr, "trap-gp-msr")
{
	uint32_t lo = 0, hi = 0;
	bool read = TRAP("rdmsr", : "+a"(lo), "+d"(hi) : "c"(0x1234567) : "r11");
	SKIP_IF(!read && platform.tcg, "QEMU TCG never faults on a bad MSR");
	EXPECT_TRAP(read, 13);
	EXPECT_TRAP(TRAP("wrmsr", : : "c"(0x1234567), "a"(0), "d"(0) : "r11"), 13);
	return trap.error == 0;
}

CHECK(124, trap_de, "trap-de")
{
	uint32_t a = 1, d = 0;
	EXPECT_TRAP(TRAP("div %2", : "+a"(a), "+d"(d) : "c"(0) : "r11"), 0);
	return OK;
}

CHECK(125, trap_bp, "trap-bp")
{
	uint64_t at;
	bool taken = TRAP("lea 2f(%%rip), %0\n\tint3\n2:", : "=r"(at) :: "r11");
	EXPECT_TRAP(taken, 3);
	note("rip %lx", trap.rip);
	return trap.rip == at;
}

static volatile uint32_t steps, debug_dr6;

static void on_debug(struct frame *f)
{
	uint64_t dr6;
	asm("mov %%dr6, %0" : "=r"(dr6));
	debug_dr6 = (uint32_t)dr6;
	asm("mov %0, %%dr6" :: "r"(0xffff0ff0ul));
	if (++steps >= 8)
		f->rflags &= ~0x100ull;
}

CHECK(126, single_step, "single-step")
{
	steps = 0;
	irq_hook[1] = on_debug;
	asm volatile("pushfq; orl $0x100, (%%rsp); popfq\n\t"
		     "nop; in $0x61, %%al; nop; cpuid; nop; nop; nop; nop; nop; nop"
		     ::: "rax", "rbx", "rcx", "rdx", "cc", "memory");
	irq_hook[1] = NULL;
	note("%u steps, dr6 %x", steps, debug_dr6);
	return steps == 8 && (debug_dr6 & 0x4000);
}

CHECK(127, watchpoint, "watchpoint")
{
	static volatile uint64_t watched;
	steps = 0;
	irq_hook[1] = on_debug;
	asm volatile("mov %0, %%dr0" :: "r"(&watched));
	asm volatile("mov %0, %%dr7" :: "r"(0x000d0402ul));
	watched = 42;
	asm volatile("mov %0, %%dr7" :: "r"(0x400ul));
	watched = 43;
	irq_hook[1] = NULL;
	uint64_t dr0;
	asm("mov %%dr0, %0" : "=r"(dr0));
	note("%u hits, dr6 %x", steps, debug_dr6);
	return steps == 1 && (debug_dr6 & 1) && dr0 == (uintptr_t)&watched;
}

CHECK(128, trap_nm, "trap-nm")
{
	write_cr0(read_cr0() | 8);
	bool taken = TRAP("movaps %%xmm0, %%xmm0", ::: "r11");
	asm volatile("clts");
	EXPECT_TRAP(taken, 7);
	return !(read_cr0() & 8);
}

CHECK(129, trap_xm, "trap-xm")
{
	uint32_t csr = 0x1d80, old = 0x1f80;
	asm volatile("ldmxcsr %0" :: "m"(csr));
	bool taken = TRAP("xorps %%xmm1, %%xmm1\n\tpcmpeqd %%xmm0, %%xmm0\n\tpsrld $25, %%xmm0\n\t"
			  "pslld $23, %%xmm0\n\tdivss %%xmm1, %%xmm0", ::: "r11", "xmm0", "xmm1");
	asm volatile("ldmxcsr %0" :: "m"(old));
	SKIP_IF(!taken && platform.tcg_cpu, "QEMU TCG has no SIMD exceptions");
	EXPECT_TRAP(taken, 19);
	return OK;
}

CHECK(130, paging, "paging-remap")
{
	static volatile uint64_t table[512] __attribute__((aligned(4096)));
	static uint64_t a[512] __attribute__((aligned(4096))), b[512] __attribute__((aligned(4096)));
	static uint64_t level2[512] __attribute__((aligned(4096)));
	const uintptr_t va = 5ull << 30;
	volatile uint64_t *p = (void *)va;
	uint64_t saved = pdpt[5];
	a[0] = 0xaaaa;
	b[0] = 0xbbbb;
	table[0] = (uintptr_t)a | 3;
	level2[0] = (uintptr_t)table | 3;
	pdpt[5] = (uintptr_t)level2 | 3;
	invlpg(va);
	bool ok = true;
	for (int i = 0; ok && i < 100; i++) {
		table[0] = (uintptr_t)a | 3;
		invlpg(va);
		ok = p[0] == 0xaaaa;
		table[0] = (uintptr_t)b | 3;
		if (i & 1)
			write_cr3(read_cr3());
		else
			invlpg(va);
		ok = ok && p[0] == 0xbbbb;
	}
	REQUIRE(ok, "stale translation");
	/* The table may be read before the access that has to mark it is done. */
	asm volatile("mfence");
	REQUIRE((table[0] & 0x60) == 0x20, "pte %lx after a read", table[0]);
	p[1] = 7;
	asm volatile("mfence");
	REQUIRE((table[0] & 0x60) == 0x60, "pte %lx after a write", table[0]);
	table[0] = (uintptr_t)b | 1;
	invlpg(va);
	EXPECT_TRAP(TRAP("movq $1, (%0)", : : "r"(p) : "r11", "memory"), 14);
	REQUIRE(trap.error == 3 && trap.cr2 == va, "read-only write: error %lx cr2 %lx", trap.error, trap.cr2);
	memcpy((uint8_t *)b + 16, "\x41\xff\xe3", 3);	/* jmp *%r11 */
	table[0] = (uintptr_t)b | 1ull << 63 | 1;
	invlpg(va);
	EXPECT_TRAP(TRAP("jmp *%0", : : "r"(va + 16) : "r11", "memory"), 14);
	REQUIRE(trap.error == 0x11, "no-execute: error %lx", trap.error);
	table[0] = 0;
	invlpg(va);
	EXPECT_TRAP(TRAP("mov (%0), %%rax", : : "r"(p) : "rax", "r11"), 14);
	pdpt[5] = saved;
	write_cr3(read_cr3());
	return trap.error == 0;
}

CHECK(140, msr_read, "msr-read")
{
	uint64_t base = rdmsr(0x1b), pat = rdmsr(0x277), cap = rdmsr(0xfe), misc = rdmsr(0x1a0);
	note("apic_base %lx pat %lx mtrrcap %lx misc_enable %lx", base, pat, cap, misc);
	return (base & 0x900) == 0x900 && (base & 0xfffff000) == platform.lapic && pat;
}

CHECK(141, msr_write, "msr-write")
{
	static const uint32_t msrs[] = {
		0xc0000081, 0xc0000082, 0xc0000083, 0xc0000084, 0xc0000100, 0xc0000101,
		0xc0000102, 0x174, 0x175, 0x176,
	};
	for (unsigned i = 0; i < sizeof(msrs) / 4; i++) {
		uint32_t msr = msrs[i];
		uint32_t lo = 0, hi = 0;
		REQUIRE(!TRAP("rdmsr", : "+a"(lo), "+d"(hi) : "c"(msr) : "r11"), "reading %x faults", msr);
		uint64_t old = rdmsr(msr), value = msr == 0xc0000084 ? 0x47700 : msr == 0x174 ? 8 :
		    msr == 0x175 || msr == 0x176 ? 0x12345678 : /* AMD keeps 32 bits */ 0x123456789000;
		REQUIRE(!TRAP("wrmsr", : : "c"(msr), "a"((uint32_t)value), "d"((uint32_t)(value >> 32)) : "r11"),
		    "writing %lx to %x faults", value, msr);
		uint64_t got = rdmsr(msr);
		wrmsr(msr, old);
		REQUIRE(got == value, "msr %x: wrote %lx, read %lx", msr, value, got);
		REQUIRE(rdmsr(msr) == old, "msr %x not restored", msr);
	}
	note("%u registers", (unsigned)(sizeof(msrs) / 4));
	return OK;
}

CHECK(142, tsc, "tsc-monotonic")
{
	uint64_t last = rdtsc(), max = 0;
	for (int i = 0; i < 100000; i++) {
		uint64_t t = rdtsc();
		REQUIRE(t >= last, "went back by %lu", last - t);
		if (t - last > max)
			max = t - last;
		last = t;
	}
	uint64_t a = rdtsc(), m = rdmsr(0x10), b = rdtsc();
	note("largest step %lu, msr %ld after rdtsc", max, (int64_t)(m - a));
	return platform.tcg || (m >= a && m <= b);
}

CHECK(143, user_mode, "user-mode")
{
	static uint8_t stack[4096] __attribute__((aligned(16)));
	extern uint64_t user_mode_run(void *stack);
	extern uint8_t user_code[], user_code_end[];
	static uint64_t saved[3];
	saved[0] = rdmsr(0xc0000081);
	saved[1] = rdmsr(0xc0000082);
	saved[2] = rdmsr(0xc0000084);
	extern uint8_t syscall_entry[];
	wrmsr(0xc0000080, rdmsr(0xc0000080) | 1);
	wrmsr(0xc0000081, 0x00100008ull << 32);
	wrmsr(0xc0000082, (uintptr_t)syscall_entry);
	wrmsr(0xc0000084, 0x300);
	uint64_t top = pml4[0], mid = pdpt[0], *dir = (uint64_t *)(pdpt[0] & ~0xfffull), low = dir[0];
	pml4[0] |= 4;
	pdpt[0] |= 4;
	for (int i = 0; i < 4; i++)
		dir[i] |= 4;
	write_cr3(read_cr3());
	uint64_t r = user_mode_run(stack + sizeof(stack));
	for (int i = 0; i < 4; i++)
		dir[i] &= ~4ull;
	(void)low;
	pml4[0] = top;
	pdpt[0] = mid;
	write_cr3(read_cr3());
	wrmsr(0xc0000081, saved[0]);
	wrmsr(0xc0000082, saved[1]);
	wrmsr(0xc0000084, saved[2]);
	(void)user_code; (void)user_code_end;
	note("syscall argument %lx, cs at entry %lx", r & 0xffffffff, r >> 32);
	return (uint32_t)r == 0x1234 + 100;
}
