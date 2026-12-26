#include "tk.h"

/* Every form runs on RAM and on a device register that hold the same value;
   the register, the flags, the buffer and the target have to end up equal.
   rdi: target, rsi: buffer, rcx: 2, eax: operand. */
#define FLAGS_ALL 0x8c5
#define FLAG_C 0x001
#define FLAGS_LOGIC 0x8c5

#define FORMS(X)							\
	X(mov_load, 4, 0, 0, "movl (%%rdi), %%eax")			\
	X(mov_load_r9_sib, 4, 0, 0, "lea -64(%%rdi), %%r10; mov $4, %%r8d; movl 32(%%r10,%%r8,8), %%r9d; mov %%r9d, %%eax") \
	X(mov_store, 4, 1, 0, "movl %%eax, (%%rdi)")			\
	X(mov_store_r15, 4, 1, 0, "mov %%eax, %%r15d; movl %%r15d, (%%rdi)") \
	X(mov_store_imm, 4, 1, 0, "movl $0x1b2c3d00, (%%rdi)")		\
	X(movnti, 4, 1, 0, "movnti %%eax, (%%rdi)")			\
	X(movbe_load, 4, 0, 0, "movbel (%%rdi), %%eax")			\
	X(push_load, 8, 0, 0, "pushq (%%rdi); popq %%rax")		\
	X(pop_store, 8, 1, 0, "pushq %%rax; popq (%%rdi)")		\
	X(cmp_reg_mem, 4, 0, FLAGS_ALL, "cmpl (%%rdi), %%eax")		\
	X(cmp_mem_reg, 4, 0, FLAGS_ALL, "cmpl %%eax, (%%rdi)")		\
	X(cmp_mem_imm8, 4, 0, FLAGS_ALL, "cmpl $1, (%%rdi)")		\
	X(cmp_mem_imm32, 4, 0, FLAGS_ALL, "cmpl $0x12345600, (%%rdi)")	\
	X(test_mem_reg, 4, 0, FLAGS_LOGIC, "testl %%eax, (%%rdi)")	\
	X(test_mem_imm, 4, 0, FLAGS_LOGIC, "testl $0x80000100, (%%rdi)") \
	X(bt_mem_imm, 4, 0, FLAG_C, "btl $12, (%%rdi)")			\
	X(bt_mem_reg, 4, 0, FLAG_C, "mov $28, %%edx; btl %%edx, (%%rdi)") \
	X(add_reg_mem, 4, 0, FLAGS_ALL, "addl (%%rdi), %%eax")		\
	X(sub_reg_mem, 4, 0, FLAGS_ALL, "subl (%%rdi), %%eax")		\
	X(and_reg_mem, 4, 0, FLAGS_LOGIC, "andl (%%rdi), %%eax")	\
	X(or_reg_mem, 4, 0, FLAGS_LOGIC, "orl (%%rdi), %%eax")		\
	X(xor_reg_mem, 4, 0, FLAGS_LOGIC, "xorl (%%rdi), %%eax")	\
	X(cmov_load, 4, 0, 0, "test %%edi, %%edi; cmovnz (%%rdi), %%eax") \
	X(movslq_load, 4, 0, 0, "movslq (%%rdi), %%rax")		\
	X(and_mem_reg, 4, 1, FLAGS_LOGIC, "andl %%eax, (%%rdi)")	\
	X(or_mem_reg, 4, 1, FLAGS_LOGIC, "orl %%eax, (%%rdi)")		\
	X(xor_mem_reg, 4, 1, FLAGS_LOGIC, "xorl %%eax, (%%rdi)")	\
	X(add_mem_reg, 4, 1, FLAGS_ALL, "andl $0x7fffff00, %%eax; addl %%eax, (%%rdi)") \
	X(sub_mem_reg, 4, 1, FLAGS_ALL, "andl $0x7fffff00, %%eax; subl %%eax, (%%rdi)") \
	X(and_mem_imm32, 4, 1, FLAGS_LOGIC, "andl $0x0ff0ff00, (%%rdi)") \
	X(and_mem_imm8, 4, 1, FLAGS_LOGIC, "andl $-16, (%%rdi)")	\
	X(or_mem_imm32, 4, 1, FLAGS_LOGIC, "orl $0x81000100, (%%rdi)")	\
	X(or_mem_imm8, 4, 1, FLAGS_LOGIC, "orl $0, (%%rdi)")		\
	X(xor_mem_imm32, 4, 1, FLAGS_LOGIC, "xorl $0xff00ff00, (%%rdi)") \
	X(not_mem, 4, 1, 0, "notl (%%rdi); andl $0xffffff00, (%%rdi)")	\
	X(shl_mem, 4, 1, FLAG_C, "shll $8, (%%rdi)")			\
	X(bts_mem, 4, 1, FLAG_C, "btsl $25, (%%rdi)")			\
	X(btr_mem, 4, 1, FLAG_C, "btrl $25, (%%rdi)")			\
	X(xchg_mem, 4, 1, 0, "xchgl %%eax, (%%rdi)")			\
	X(lock_or, 4, 1, FLAGS_LOGIC, "lock orl $0x02000200, (%%rdi)")	\
	X(cmpxchg_miss, 4, 1, 0x40, "mov $0x11220000, %%edx; lock cmpxchgl %%edx, (%%rdi)") \
	X(cmpxchg_hit, 4, 1, 0x40, "movl (%%rdi), %%eax; mov $0x11220000, %%edx; lock cmpxchgl %%edx, (%%rdi)") \
	X(xadd, 4, 1, 0, "and $0x7fffff00, %%eax; lock xaddl %%eax, (%%rdi)") \
	X(movzbl, 1, 0, 0, "movzbl 3(%%rdi), %%eax")			\
	X(movzwl, 2, 0, 0, "movzwl 2(%%rdi), %%eax")			\
	X(movsbl, 1, 0, 0, "movsbl 3(%%rdi), %%eax")			\
	X(movswl, 2, 0, 0, "movswl 2(%%rdi), %%eax")			\
	X(movb_load, 1, 0, 0, "movb 1(%%rdi), %%al")			\
	X(movb_load_ah, 1, 0, 0, "movb 1(%%rdi), %%ah")			\
	X(movw_load, 2, 0, 0, "movw 2(%%rdi), %%ax")			\
	X(testb_imm, 1, 0, FLAGS_LOGIC, "testb $0x10, 1(%%rdi)")	\
	X(cmpb_imm, 1, 0, FLAGS_ALL, "cmpb $0x34, 1(%%rdi)")		\
	X(mov_load64, 8, 0, 0, "movq (%%rdi), %%rax")			\
	X(mov_store64, 8, 1, 0, "movq %%rax, (%%rdi)")			\
	X(mov_store64_imm, 8, 1, 0, "movq $0x1b2c3d00, (%%rdi)")	\
	X(or_mem64, 8, 1, FLAGS_LOGIC, "orq $0x100, (%%rdi)")		\
	X(cmp_mem64, 8, 0, FLAGS_ALL, "cmpq %%rax, (%%rdi)")		\
	X(stosl, 4, 1, 0, "stosl")					\
	X(movsl_store, 4, 1, 0, "movsl")				\
	X(movsl_load, 4, 0, 0, "xchg %%rsi, %%rdi; movsl")		\
	X(lodsl, 4, 0, 0, "xchg %%rsi, %%rdi; lodsl")			\
	X(rep_stosl, 8, 1, 0, "and $0x7fffff00, %%eax; rep stosl")	\
	X(rep_movsl_store, 8, 1, 0, "rep movsl")			\
	X(rep_movsl_load, 8, 0, 0, "xchg %%rsi, %%rdi; rep movsl")	\
	X(rep_movsl_down, 8, 0, 0, "xchg %%rsi, %%rdi; add $4, %%rsi; add $4, %%rdi; std; rep movsl; cld") \
	X(stosq, 8, 1, 0, "stosq")					\
	X(movsq_load, 8, 0, 0, "xchg %%rsi, %%rdi; movsq")		\
	X(movd_load, 4, 0, 0, "movd (%%rdi), %%xmm0; movd %%xmm0, %%eax") \
	X(movd_store, 4, 1, 0, "movd %%eax, %%xmm0; movd %%xmm0, (%%rdi)") \
	X(movss_load, 4, 0, 0, "movss (%%rdi), %%xmm0; movd %%xmm0, %%eax") \
	X(movq_load, 8, 0, 0, "movq (%%rdi), %%xmm0; movq %%xmm0, (%%rsi)") \
	X(movq_store, 8, 1, 0, "movq (%%rsi), %%xmm0; movq %%xmm0, (%%rdi)") \
	X(movdqa_load, 16, 0, 0, "movdqa (%%rdi), %%xmm0; movdqu %%xmm0, (%%rsi)") \
	X(movdqu_load, 16, 0, 0, "movdqu (%%rdi), %%xmm9; movdqu %%xmm9, (%%rsi)") \
	X(movaps_load, 16, 0, 0, "movaps (%%rdi), %%xmm0; movdqu %%xmm0, (%%rsi)") \
	X(movups_load, 16, 0, 0, "movups (%%rdi), %%xmm0; movdqu %%xmm0, (%%rsi)") \
	X(movdqa_store, 16, 1, 0, "movdqu (%%rsi), %%xmm0; movdqa %%xmm0, (%%rdi)") \
	X(movdqu_store, 16, 1, 0, "movdqu (%%rsi), %%xmm9; movdqu %%xmm9, (%%rdi)") \
	X(movaps_store, 16, 1, 0, "movdqu (%%rsi), %%xmm0; movaps %%xmm0, (%%rdi)") \
	X(movups_store, 16, 1, 0, "movdqu (%%rsi), %%xmm0; movups %%xmm0, (%%rdi)") \
	X(movntdq_store, 16, 1, 0, "movdqu (%%rsi), %%xmm0; movntdq %%xmm0, (%%rdi)") \
	X(movntps_store, 16, 1, 0, "movdqu (%%rsi), %%xmm0; movntps %%xmm0, (%%rdi)")

struct state { uint64_t rax, flags; uint32_t buffer[4]; };

#define DEFINE(id, size, store, flags_, insn)				\
	static void form_##id(uintptr_t target, struct state *s)	\
	{								\
		uint64_t di = target, si = (uintptr_t)s->buffer, cx = 2; \
		asm volatile(insn "\n\tpushfq; popq %1"			\
			     : "+a"(s->rax), "=&b"(s->flags), "+D"(di), "+S"(si), "+c"(cx) \
			     :: "rdx", "r8", "r9", "r10", "r15", "xmm0", "xmm9", "memory", "cc"); \
	}
FORMS(DEFINE)

static void moffs(uintptr_t target, struct state *s, uint8_t opcode)
{
	static uint8_t code[10] __attribute__((aligned(16)));
	code[0] = opcode;
	memcpy(code + 1, &target, 8);
	code[9] = 0xc3;
	asm volatile("cpuid; mov %1, %%eax; call *%2; mov %%rax, %0"
		     : "=m"(s->rax) : "m"(s->rax), "r"(code) : "rax", "rbx", "rcx", "rdx", "memory");
	s->flags = 0;
}
static void form_mov_load_moffs(uintptr_t target, struct state *s) { moffs(target, s, 0xa1); }
static void form_mov_store_moffs(uintptr_t target, struct state *s) { moffs(target, s, 0xa3); }

#define ROW(id, size, store, flags_, insn) { #id, form_##id, size, store, flags_ },
static const struct form {
	const char *name;
	void (*run)(uintptr_t, struct state *);
	uint8_t size;
	bool store;
	uint32_t flags;
} forms[] = {
	FORMS(ROW)
	{ "mov_load_moffs", form_mov_load_moffs, 4, false, 0 },
	{ "mov_store_moffs", form_mov_store_moffs, 4, true, 0 },
};

struct target {
	const char *name;
	uintptr_t base;
	unsigned offset, dwords;	/* the register in its 16 bytes; how many of them exist */
	uint32_t writable[4];
	unsigned load_sizes, store_sizes;
};

static uint32_t peek(uintptr_t a)
{
	uint32_t v;
	asm volatile("movl (%1), %0" : "=r"(v) : "r"(a));
	return v;
}
static void poke(uintptr_t a, uint32_t v) { asm volatile("movl %0, (%1)" :: "r"(v), "r"(a) : "memory"); }

static enum result run_forms(const struct target *t)
{
	static uint32_t ram[4] __attribute__((aligned(16)));
	static char without[256];
	bool quiet = option("quiet", NULL, 0);
	unsigned tried = 0, wrong = 0;
	uint32_t r[4];
	cpuid(1, 0, r);
	/* Linux' KVM emulates MMIO itself and knows no MMX/SSE scalar moves. */
	bool scalar = !(platform.kvm || option("kvm", NULL, 0));
	option("noform", without, sizeof(without));
	for (const struct form *f = forms; f < forms + sizeof(forms) / sizeof(*forms); f++) {
		if (!((f->store ? t->store_sizes : t->load_sizes) & f->size))
			continue;
		if (f->run == form_movbe_load && !(r[2] >> 22 & 1))
			continue;
		if (!scalar && listed("movd_*,movss_*,movq_*", f->name))
			continue;
		if (listed(without, f->name))
			continue;
		if (!quiet)
			printf("form %s %s\n", t->name, f->name);
		tried++;
		bool ok = true;
		for (unsigned round = 0; round < 2 && ok; round++) {
			struct state a = { .rax = round ? 0xfedcba9800000000 : 0x9a3b5c0076543200,
			    .buffer = { 0x11223300, 0x8899aa00, 0x5a5b5c00, 0x01020300 } }, b = a;
			uint32_t end[4];
			unsigned at = f->size == 16 ? 0 : t->offset;
			poke(t->base + t->offset, round ? 0xf1e2d300 : 0x12345600);
			for (unsigned i = 0; i < t->dwords; i++)
				ram[i] = peek(t->base + 4 * i);
			f->run((uintptr_t)ram + at, &a);
			f->run(t->base + at, &b);
			for (unsigned i = 0; i < t->dwords; i++) {
				end[i] = peek(t->base + 4 * i);
				ok = ok && !((end[i] ^ ram[i]) & t->writable[i]);
			}
			ok = ok && a.rax == b.rax && !((a.flags ^ b.flags) & f->flags) &&
			    !memcmp(a.buffer, b.buffer, 16);
			if (!ok) {
				unsigned w = t->offset / 4;
				printf("  %s %s: rax %lx, RAM gives %lx; register %x, RAM %x; flags %lx, RAM %lx; buffer %x %x, RAM %x %x\n",
				    t->name, f->name, b.rax, a.rax, end[w], ram[w], b.flags & f->flags,
				    a.flags & f->flags, b.buffer[0], b.buffer[1], a.buffer[0], a.buffer[1]);
			}
		}
		wrong += !ok;
	}
	note("%u forms, %u wrong", tried, wrong);
	return wrong == 0;
}

CHECK(900, mmio_lapic, "mmio-lapic")
{
	SKIP_IF(x2apic(), "the local APIC is reached over MSRs");
	struct target t = { "lapic", platform.lapic + 0x380, 0, 1, { 0xffffffff }, 4, 4 };
	lapic_write(0x320, 0x10000 | VEC_TIMER);
	enum result r = run_forms(&t);
	timer_stop();
	return r;
}

CHECK(901, mmio_ioapic, "mmio-ioapic")
{
	struct target t = { "ioapic", platform.ioapic + 0x10, 0, 1, { 0xff000000 }, 4, 4 };
	uint32_t old = ioapic_read(0x11 + 2 * 5);
	enum result r = run_forms(&t);
	ioapic_write(0x11 + 2 * 5, old);
	return r;
}

CHECK(902, mmio_hpet, "mmio-hpet")
{
	SKIP_IF(!platform.hpet, "no HPET");
	struct target t = { "hpet", platform.hpet_base + 0x100, 8, 4, { 0, 0, 0xffffffff, 0 }, 4 | 8 | 16, 4 | 8 | 16 };
	uint32_t old = read32(platform.hpet_base + 0x10);
	write32(platform.hpet_base + 0x10, 0);
	write64(platform.hpet_base + 0x100, 0);
	enum result r = run_forms(&t);
	write64(platform.hpet_base + 0x100, 0);
	write32(platform.hpet_base + 0x10, old);
	return r;
}

CHECK(903, mmio_bar, "mmio-pci-bar")
{
	struct pci_device *d = NULL;
	for (unsigned i = 0; i < pci_count && !d; i++)
		if (pci_devices[i].class_code >> 8 == 0x0106)
			d = &pci_devices[i];
	SKIP_IF(!d, "no AHCI controller");
	REQUIRE(d->bar[5] && !d->bar_io[5], "no BAR 5");
	pci_write(d, 4, 2, pci_read(d, 4, 2) | 6);
	uintptr_t bar = (uintptr_t)map_device(d->bar[5]);
	unsigned port = (unsigned)__builtin_ctz(read32(bar + 0xc) | 1u << 31);
	uintptr_t p = bar + 0x100 + 0x80 * port;
	uint32_t command = read32(p + 0x18), clb = read32(p), fb = read32(p + 8);
	write32(p + 0x18, command & ~0x11u);
	REQUIRE(WAIT_FOR(!(read32(p + 0x18) & 0xc000), 500), "port %u does not stop", port);
	struct target t = { "ahci", p, 8, 4, { 0xfffffc00, 0, 0xffffff00, 0 }, 1 | 2 | 4 | 8 | 16, 4 | 8 | 16 };
	enum result r = run_forms(&t);
	write32(p, clb);
	write32(p + 8, fb);
	return r;
}
