#include "tk.h"

/* What a program in ring 3 can do to the VM with one instruction: each must come
   back as the CPU gives it outside a VM (vmcall and rdtscp have some leeway, see
   ../README.md) and never end the VM. */

#define NONE 0xff
#define XSETBV 0xfe
#define RDTSCP 0xfd
#define HYPERCALL 0xfc

#define RING3(X)							\
	X(vmcall, "mov $0x5a5a, %eax", "vmcall", HYPERCALL)			\
	X(cpuid, "xor %eax, %eax; xor %ecx, %ecx", "cpuid", NONE)	\
	X(rdmsr, "mov $0x10, %ecx", "rdmsr", 13)			\
	X(wrmsr, "mov $0xc0000103, %ecx; xor %eax, %eax; xor %edx, %edx", "wrmsr", 13) \
	X(in, "", "in $0x80, %al", 13)					\
	X(out, "", "out %al, $0x80", 13)				\
	X(hlt, "", "hlt", 13)						\
	X(monitor, "mov %rsp, %rax; xor %ecx, %ecx; xor %edx, %edx", "monitor", 6) \
	X(mwait, "xor %eax, %eax; xor %ecx, %ecx", "mwait", 6)		\
	X(xsetbv, "xor %ecx, %ecx; mov $3, %eax; xor %edx, %edx", "xsetbv", XSETBV) \
	X(invd, "", "invd", 13)						\
	X(wbinvd, "", "wbinvd", 13)					\
	X(vmxon, "", "vmxon (%rsp)", 6)					\
	X(vmclear, "", "vmclear (%rsp)", 6)				\
	X(vmptrld, "", "vmptrld (%rsp)", 6)				\
	X(vmread, "xor %eax, %eax", "vmread %rax, %rbx", 6)		\
	X(vmwrite, "xor %eax, %eax", "vmwrite %rbx, %rax", 6)		\
	X(vmlaunch, "", "vmlaunch", 6)					\
	X(vmresume, "", "vmresume", 6)					\
	X(vmxoff, "", "vmxoff", 6)					\
	X(invept, "mov $1, %eax", "invept (%rsp), %rax", 6)		\
	X(invvpid, "mov $1, %eax", "invvpid (%rsp), %rax", 6)		\
	X(getsec, "xor %eax, %eax", "getsec", 6)			\
	X(rdpmc, "xor %ecx, %ecx", "rdpmc", 13)				\
	X(rdtsc, "", "rdtsc", NONE)					\
	X(rdtscp, "", "rdtscp", RDTSCP)					\
	X(int3, "", "int3", 3)

#define CODE(name, setup, insn, want)					\
	"r3_" #name ":\n\t" setup "\n"					\
	"r3_" #name "_insn:\n\t" insn "\n"				\
	"r3_" #name "_end:\n\tud2\n"

asm(".pushsection .rodata.ring3, \"a\"\n"
    ".balign 4096\n"
    "ring3_code:\n" RING3(CODE)
    "ring3_code_end:\n"
    ".balign 4096\n"
    ".popsection");

#define DECLARE(name, setup, insn, want)				\
	extern const uint8_t r3_##name[], r3_##name##_insn[], r3_##name##_end[];
RING3(DECLARE)
extern const uint8_t ring3_code[], ring3_code_end[];

struct ring3_insn {
	const char *name;
	const uint8_t *enter, *insn, *end;
	uint8_t want;
};

#define ENTRY(name, setup, insn, want) { #name, r3_##name, r3_##name##_insn, r3_##name##_end, want },
static const struct ring3_insn insns[] = { RING3(ENTRY) };

#define USER_BASE 0x8000000000ull
#define USER_STACK (USER_BASE + 0x1800)

static uint64_t user_pdpt[512] __attribute__((aligned(4096)));
static uint64_t user_pd[512] __attribute__((aligned(4096)));
static uint64_t user_pt[512] __attribute__((aligned(4096)));
static uint8_t user_stack[4096] __attribute__((aligned(4096)));

static uint64_t back[8];
static volatile struct {
	uint64_t insn, end, error, rax, rip, cs;
	uint8_t vector;
	bool stray;
} now;

static uint64_t user_address(const uint8_t *p)
{
	return USER_BASE + ((uintptr_t)p - (uintptr_t)ring3_code);
}

static void from_ring3(struct frame *f)
{
	bool user = (f->cs & 3) == 3;
	if (user && f->rip == now.insn) {
		now.vector = (uint8_t)f->vector;
		now.error = f->error;
		f->rip = now.end;
		return;
	}
	if (user && f->rip == now.end && f->vector != 6) {
		now.vector = (uint8_t)f->vector;
		now.error = f->error;
		return;
	}
	if (!user || f->rip != now.end) {
		now.stray = true;
		now.vector = (uint8_t)f->vector;
		now.rip = f->rip;
		now.cs = f->cs;
	}
	now.rax = f->rax;
	rewind(back);
}

static void enter_ring3(uint64_t rip)
{
	asm volatile("push %0; push %1; push $2; push %2; push %3; iretq"
		     :: "i"(USER_DATA), "r"(USER_STACK), "i"(USER_CODE), "r"(rip) : "memory");
	__builtin_unreachable();
}

static void text(char *buf, size_t size, const char *fmt, ...)
{
	va_list ap;
	va_start(ap, fmt);
	vformat(buf, size, fmt, ap);
	va_end(ap);
}

static void outcome(char *buf, size_t size, uint8_t v, bool coded, uint64_t error)
{
	static const char *const names[32] = {
		"#DE", "#DB", "NMI", "#BP", "#OF", "#BR", "#UD", "#NM", "#DF", NULL, "#TS", "#NP",
		"#SS", "#GP", "#PF", NULL, "#MF", "#AC", "#MC", "#XM", "#VE", "#CP",
	};
	if (v == NONE)
		text(buf, size, "none");
	else if (coded && v < 32 && names[v] && (v == 8 || (v >= 10 && v <= 14) || v == 17 || v == 21))
		text(buf, size, "%s(%lx)", names[v], error);
	else if (v < 32 && names[v])
		text(buf, size, "%s", names[v]);
	else
		text(buf, size, "vector %u", v);
}

static bool has_rdtscp(void)
{
	uint32_t r[4];
	cpuid(0x80000000, 0, r);
	if (r[0] < 0x80000001)
		return false;
	cpuid(0x80000001, 0, r);
	return r[3] >> 27 & 1;
}

CHECK(990, ring3, "ring3-instructions")
{
	uint32_t r[4];
	cpuid(1, 0, r);
	bool xsave = r[2] >> 26 & 1;
	const bool rdtscp = has_rdtscp();
	REQUIRE(ring3_code_end - ring3_code <= 4096, "ring-3 code is %lu bytes",
	    (uint64_t)(ring3_code_end - ring3_code));

	uint64_t cr4 = read_cr4();
	uint64_t mine = cr4 & ~(1ull << 2 | 1ull << 8 | 1ull << 13 | 1ull << 14);
	if (xsave)
		mine |= 1ull << 18;
	write_cr4(mine);

	uint64_t saved_pml4 = pml4[1];
	user_pt[0] = (uintptr_t)ring3_code | 5;
	user_pt[1] = (uintptr_t)user_stack | 1ull << 63 | 7;
	user_pd[0] = (uintptr_t)user_pt | 7;
	user_pdpt[0] = (uintptr_t)user_pd | 7;
	pml4[1] = (uintptr_t)user_pdpt | 7;
	write_cr3(read_cr3());

	for (unsigned v = 0; v < 32; v++)
		if (v != 2)
			irq_hook[v] = from_ring3;

	bool quiet = option("quiet", NULL, 0);
	unsigned count = sizeof(insns) / sizeof(insns[0]), wrong = 0;
	char first[96] = "";
	for (unsigned i = 0; i < count; i++) {
		const struct ring3_insn *e = &insns[i];
		uint8_t want = e->want == XSETBV ? (xsave ? 13 : 6) : e->want == RDTSCP ? NONE :
		    e->want == HYPERCALL ? 6 : e->want;
		now.insn = user_address(e->insn);
		now.end = user_address(e->end);
		now.vector = NONE;
		now.stray = false;
		if (!quiet)
			printf("ring3 %s ", e->name);
		if (checkpoint(back) == 0)
			enter_ring3(user_address(e->enter));
		asm volatile("mov %0, %%ds; mov %0, %%es; mov %0, %%ss" :: "r"(0x10));

		char got[64], line[96];
		outcome(got, sizeof(got), now.vector, true, now.error);
		bool good = !now.stray && now.vector == want;
		const char *also = "";
		if (!good && !now.stray && e->want == HYPERCALL && now.vector == 13)
			good = true;
		else if (!good && !now.stray && e->want == HYPERCALL && now.vector == NONE && now.rax == ~0ull)
			good = true, also = ", rax -1 (KVM's answer to a hypercall from ring 3)";
		else if (!good && !now.stray && e->want == RDTSCP && !rdtscp && now.vector == 6)
			good = true, also = " (cpuid hides rdtscp)";
		if (now.stray)
			text(line, sizeof(line), "%s at %lx cs %lx, want ", got, now.rip, now.cs);
		else
			text(line, sizeof(line), good ? "%s%s" : "%s%s, want ", got, also);
		if (!good) {
			size_t n = strlen(line);
			outcome(line + n, sizeof(line) - n, want, false, 0);
			if (!wrong++)
				text(first, sizeof(first), "%s: %s", e->name, line);
		}
		if (quiet && !good)
			printf("ring3 %s ", e->name);
		if (!quiet || !good)
			printf("%s\n", line);
	}

	for (unsigned v = 0; v < 32; v++)
		if (v != 2)
			irq_hook[v] = NULL;
	pml4[1] = saved_pml4;
	write_cr3(read_cr3());
	write_cr4(cr4);
	REQUIRE(!wrong, "%u of %u wrong, first %s", wrong, count, first);
	note("the VM survived all %u, each with an allowed outcome (cr4 tsd 0, pce 0, osxsave %u)",
	    count, xsave);
	return OK;
}
