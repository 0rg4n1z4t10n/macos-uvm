/*
 * Every instruction the emulator knows, with random operands and addressing
 * forms, against the same instruction run by this machine's CPU.
 */
#include "insn.h"
#include "check.h"
#include <sys/param.h>
#include <xhyve/support/psl.h>

#define NONE 0
#define SSE 0x10
#define STACK 0x20
#define BITS 0x40 /* the bit offset register moves the address */
#define LOCK 0x80 /* may be locked */
#define BYTE 0x100
#define W64 0x200 /* only with REX.W */
#define NO66 0x400
#define AF PSL_AF
#define UNDEF_BT (PSL_V | PSL_N | PSL_AF | PSL_PF)

static const struct form {
	const char *name;
	uint8_t pfx, esc, op;
	int8_t digit; /* ModRM.reg, or -1 for a register */
	uint8_t imm; /* bytes, or 4 for as many as the operand size, up to 4 */
	uint16_t f;
	uint16_t undef;
} forms[] = {
	{ "mov r/m8, r8", 0, 0, 0x88, -1, 0, BYTE, 0 },
	{ "mov r/m, r", 0, 0, 0x89, -1, 0, 0, 0 },
	{ "mov r8, r/m8", 0, 0, 0x8a, -1, 0, BYTE, 0 },
	{ "mov r, r/m", 0, 0, 0x8b, -1, 0, 0, 0 },
	{ "mov r/m8, imm8", 0, 0, 0xc6, 0, 1, BYTE, 0 },
	{ "mov r/m, imm", 0, 0, 0xc7, 0, 4, 0, 0 },
	{ "movzx r, r/m8", 0, 0x0f, 0xb6, -1, 0, 0, 0 },
	{ "movzx r, r/m16", 0, 0x0f, 0xb7, -1, 0, 0, 0 },
	{ "movsx r, r/m8", 0, 0x0f, 0xbe, -1, 0, 0, 0 },
	{ "movsx r, r/m16", 0, 0x0f, 0xbf, -1, 0, 0, 0 },
	{ "movsxd r, r/m32", 0, 0, 0x63, -1, 0, 0, 0 },
	{ "movnti m, r", 0, 0x0f, 0xc3, -1, 0, NO66, 0 },
	{ "test r/m8, r8", 0, 0, 0x84, -1, 0, BYTE, AF },
	{ "test r/m, r", 0, 0, 0x85, -1, 0, 0, AF },
	{ "test r/m8, imm8", 0, 0, 0xf6, 0, 1, BYTE, AF },
	{ "test r/m, imm", 0, 0, 0xf7, 0, 4, 0, AF },
	{ "not r/m8", 0, 0, 0xf6, 2, 0, BYTE | LOCK, 0 },
	{ "not r/m", 0, 0, 0xf7, 2, 0, LOCK, 0 },
	{ "neg r/m8", 0, 0, 0xf6, 3, 0, BYTE | LOCK, 0 },
	{ "neg r/m", 0, 0, 0xf7, 3, 0, LOCK, 0 },
	{ "inc r/m8", 0, 0, 0xfe, 0, 0, BYTE | LOCK, 0 },
	{ "inc r/m", 0, 0, 0xff, 0, 0, LOCK, 0 },
	{ "dec r/m8", 0, 0, 0xfe, 1, 0, BYTE | LOCK, 0 },
	{ "dec r/m", 0, 0, 0xff, 1, 0, LOCK, 0 },
	{ "xchg r/m8, r8", 0, 0, 0x86, -1, 0, BYTE | LOCK, 0 },
	{ "xchg r/m, r", 0, 0, 0x87, -1, 0, LOCK, 0 },
	{ "xadd r/m8, r8", 0, 0x0f, 0xc0, -1, 0, BYTE | LOCK, 0 },
	{ "xadd r/m, r", 0, 0x0f, 0xc1, -1, 0, LOCK, 0 },
	{ "cmpxchg r/m8, r8", 0, 0x0f, 0xb0, -1, 0, BYTE | LOCK, 0 },
	{ "cmpxchg r/m, r", 0, 0x0f, 0xb1, -1, 0, LOCK, 0 },
	{ "bt r/m, imm8", 0, 0x0f, 0xba, 4, 1, 0, UNDEF_BT },
	{ "bts r/m, imm8", 0, 0x0f, 0xba, 5, 1, LOCK, UNDEF_BT },
	{ "btr r/m, imm8", 0, 0x0f, 0xba, 6, 1, LOCK, UNDEF_BT },
	{ "btc r/m, imm8", 0, 0x0f, 0xba, 7, 1, LOCK, UNDEF_BT },
	{ "bt r/m, r", 0, 0x0f, 0xa3, -1, 0, BITS, UNDEF_BT },
	{ "bts r/m, r", 0, 0x0f, 0xab, -1, 0, BITS | LOCK, UNDEF_BT },
	{ "btr r/m, r", 0, 0x0f, 0xb3, -1, 0, BITS | LOCK, UNDEF_BT },
	{ "btc r/m, r", 0, 0x0f, 0xbb, -1, 0, BITS | LOCK, UNDEF_BT },
	{ "push r/m", 0, 0, 0xff, 6, 0, STACK, 0 },
	{ "pop r/m", 0, 0, 0x8f, 0, 0, STACK, 0 },
	{ "movups x, m", 0, 0x0f, 0x10, -1, 0, SSE, 0 },
	{ "movups m, x", 0, 0x0f, 0x11, -1, 0, SSE, 0 },
	{ "movupd x, m", 0x66, 0x0f, 0x10, -1, 0, SSE, 0 },
	{ "movss x, m", 0xf3, 0x0f, 0x10, -1, 0, SSE, 0 },
	{ "movss m, x", 0xf3, 0x0f, 0x11, -1, 0, SSE, 0 },
	{ "movsd x, m", 0xf2, 0x0f, 0x10, -1, 0, SSE, 0 },
	{ "movsd m, x", 0xf2, 0x0f, 0x11, -1, 0, SSE, 0 },
	{ "movaps x, m", 0, 0x0f, 0x28, -1, 0, SSE, 0 },
	{ "movapd m, x", 0x66, 0x0f, 0x29, -1, 0, SSE, 0 },
	{ "movntps m, x", 0, 0x0f, 0x2b, -1, 0, SSE, 0 },
	{ "movdqa x, m", 0x66, 0x0f, 0x6f, -1, 0, SSE, 0 },
	{ "movdqu x, m", 0xf3, 0x0f, 0x6f, -1, 0, SSE, 0 },
	{ "movdqa m, x", 0x66, 0x0f, 0x7f, -1, 0, SSE, 0 },
	{ "movdqu m, x", 0xf3, 0x0f, 0x7f, -1, 0, SSE, 0 },
	{ "movntdq m, x", 0x66, 0x0f, 0xe7, -1, 0, SSE, 0 },
};

static uint64_t
rnd(void)
{
	static uint64_t x = 88172645463325252ull;

	x ^= x << 13;
	x ^= x >> 7;
	x ^= x << 17;
	return (x * 0x2545f4914f6cdd1dull);
}

static uint64_t
rnd_value(void)
{
	uint64_t v = rnd();

	switch (rnd() % 6) {
	case 0: return (v & 1);
	case 1: return (~0ull - (v & 1));
	case 2: return (0x7f7f7f7f80808080ull);
	case 3: return (1ull << v % 64);
	default: return (v);
	}
}

static struct insn_env env;
static struct insn_cpu start, native, emulated;

static void
rnd_cpu(void)
{
	static uint8_t fx[512] __attribute__((aligned(16)));

	__asm__("fxsave %0" : "=m"(fx));
	for (int i = 0; i < 16; i++)
		start.r[i] = rnd_value();
	start.rflags = (rnd() & (PSL_C | PSL_PF | PSL_AF | PSL_Z | PSL_N | PSL_V)) | 0x202;
	for (int i = 160; i < 416; i++)
		fx[i] = (uint8_t)rnd();
	memcpy(start.fx, fx, 512);
	for (int i = 0; i < INSN_MMIO; i += 8) {
		uint64_t v = rnd_value();

		memcpy(start.mmio + i, &v, 8);
	}
	for (int i = 0; i < INSN_RAM; i += 8) {
		uint64_t v = rnd();

		memcpy(start.ram + i, &v, 8);
	}
}

static int failures;

static void
compare(const char *name, const uint8_t *insn, int len, uint64_t undef)
{
	const char *what = NULL;

	for (int i = 0; i < 16; i++)
		if (native.r[i] != emulated.r[i])
			what = "registers";
	if ((native.rflags ^ emulated.rflags) & ~undef)
		what = "flags";
	if (memcmp(native.fx + 160, emulated.fx + 160, 256) != 0)
		what = "XMM registers";
	if (memcmp(native.mmio, emulated.mmio, INSN_MMIO) != 0)
		what = "device memory";
	if (memcmp(native.ram, emulated.ram, INSN_RAM) != 0)
		what = "RAM";
	if (what == NULL)
		return;
	failures++;
	fprintf(stderr, "%s: %s differ:", name, what);
	for (int i = 0; i < len; i++)
		fprintf(stderr, " %02x", insn[i]);
	fprintf(stderr, "\n");
}

/* False if this form can't reach device memory with what was picked. */
static bool
try_form(const struct form *f)
{
	uint8_t insn[16];
	int len = 0, rex = 0, size, mod = (int)(rnd() % 3), rm = (int)(rnd() % 8), reg, base = -1, index = -1, scale = 0, disp_at, imm;
	bool a32 = rnd() % 8 == 0, again;
	int64_t disp = 0;
	uint64_t target = (uint64_t)insn_mmio + 1024 + rnd() % 2048, ea, mask;

	rnd_cpu();
	if (rnd() % 2) /* for cmpxchg to succeed */
		memcpy(start.mmio + (target - (uint64_t)insn_mmio), &start.r[RAX], 8);
	if (f->f & SSE)
		target &= ~15ull;
	if (rnd() % 2)
		rex = 0x40 | (int)(rnd() % 16);
	if (f->f & W64)
		rex |= 0x48;
	if (rnd() % 8 == 0)
		insn[len++] = 0x3e;
	if (a32)
		insn[len++] = 0x67;
	if ((f->f & LOCK) && rnd() % 4 == 0)
		insn[len++] = 0xf0;
	size = 4;
	if (f->pfx)
		insn[len++] = f->pfx;
	else if (!(f->f & (SSE | NO66)) && rnd() % 4 == 0) {
		insn[len++] = 0x66;
		size = 2;
	}
	if (rex & 8)
		size = 8;
	if (rex)
		insn[len++] = (uint8_t)rex;
	if (f->f & STACK) {
		start.r[RSP] = (uint64_t)insn_ram + 4096 + rnd() % 64;
		size = size == 2 ? 2 : 8;
	}
	if (f->esc)
		insn[len++] = f->esc;
	insn[len++] = f->op;
	reg = f->digit >= 0 ? f->digit : (int)(rnd() % 8);
	insn[len++] = (uint8_t)(mod << 6 | reg << 3 | rm);
	reg |= (rex & 4) << 1;
	if (rm == 4) {
		int sib = (int)(rnd() % 256);

		insn[len++] = (uint8_t)sib;
		scale = sib >> 6;
		index = (sib >> 3 & 7) | (rex & 2) << 2;
		if (index == 4)
			index = -1;
		if (mod != 0 || (sib & 7) != 5)
			base = (sib & 7) | (rex & 1) << 3;
	} else if (mod != 0 || rm != 5)
		base = rm | (rex & 1) << 3;

	disp_at = len;
	if (mod == 1) {
		disp = (int8_t)rnd();
		len += 1;
	} else if (mod == 2 || base < 0) {
		disp = (int32_t)rnd() / 2;
		len += 4;
	}
	imm = f->imm == 4 ? MIN(size, 4) : f->imm;
	len += imm;

	mask = a32 ? 0xffffffff : ~0ull;
	if (f->f & BITS) {
		start.r[reg] = rnd() % 4096 - 2048;
		if (base == reg)
			return (false);
	}
	if (base >= 0 && base != RSP && base != index) {
		start.r[base] = target - (uint64_t)disp - (index < 0 ? 0 : start.r[index] << scale);
		if (a32 && base != reg)
			start.r[base] ^= rnd() << 32;
	} else if (base == RSP && mod == 2 && (index < 0 || (index != RSP && index != reg))) {
		if (f->op == 0x8f)
			return (false);
		start.r[RSP] = (uint64_t)insn_ram + 4096;
		if (index >= 0)
			start.r[index] = rnd() % 256;
		disp = (int64_t)(target - start.r[RSP] - (index < 0 ? 0 : start.r[index] << scale));
	} else if (base < 0 && index < 0) {
		disp = (int64_t)(target - (rm == 5 ? (uint64_t)insn_hole + (uint64_t)len : 0));
	} else if (base < 0 && scale == 0 && index != reg) {
		start.r[index] = target - (uint64_t)disp;
	} else
		return (false);
	CHECK(disp == (int32_t)disp);
	memcpy(insn + disp_at, &disp, (size_t)(len - imm - disp_at));
	for (int i = len - imm; i < len; i++)
		insn[i] = (uint8_t)rnd();

	ea = (uint64_t)disp + (index < 0 ? 0 : start.r[index] << scale);
	ea += base >= 0 ? start.r[base] : rm == 5 ? (uint64_t)insn_hole + (uint64_t)len : 0;
	ea &= mask;
	if (f->f & BITS) {
		int64_t bit = size == 8 ? (int64_t)start.r[reg] : size == 4 ? (int32_t)start.r[reg] : (int16_t)start.r[reg];

		ea += (uint64_t)((bit >> (size == 8 ? 6 : size == 4 ? 5 : 4)) * size);
		ea &= mask;
	}
	if (ea - (uint64_t)insn_mmio > INSN_MMIO - 16)
		return (false);
	native = emulated = start;
	insn_native(&native, insn, len);
	if (!insn_emulate(&emulated, &env, insn, rnd() % 2 ? len : VIE_INST_SIZE, ea, ea, &again)) {
		failures++;
		fprintf(stderr, "%s: not emulated:", f->name);
		for (int i = 0; i < len; i++)
			fprintf(stderr, " %02x", insn[i]);
		fprintf(stderr, "\n");
		return (true);
	}
	compare(f->name, insn, len, f->undef);
	return (true);
}

static void
test_form(const struct form *f)
{
	int before = failures;

	for (int n = 0; n < 4000 && failures - before < 3;)
		n += try_form(f);
}

static void
test_forms(void)
{
	for (size_t i = 0; i < sizeof(forms) / sizeof(forms[0]); i++)
		test_form(&forms[i]);
}

/* add to cmp in all their encodings */
static void
test_arithmetic(void)
{
	static const struct { const char *name; uint16_t undef, f; } ops[] = {
		{ "add", 0, LOCK }, { "or", AF, LOCK }, { "adc", 0, LOCK }, { "sbb", 0, LOCK },
		{ "and", AF, LOCK }, { "sub", 0, LOCK }, { "xor", AF, LOCK }, { "cmp", 0, 0 }
	};

	for (int op = 0; op < 8; op++) {
		for (int form = 0; form < 7; form++) {
			static const uint8_t group[] = { 0x80, 0x81, 0x83 };
			struct form f = { ops[op].name, 0, 0, (uint8_t)(op << 3 | form), -1, 0, 0, ops[op].undef };

			if (form >= 4) {
				f.op = group[form - 4];
				f.digit = (int8_t)op;
				f.imm = f.op == 0x81 ? 4 : 1;
			}
			if (form != 2 && form != 3)
				f.f |= ops[op].f;
			if (form == 0 || form == 2 || form == 4)
				f.f |= BYTE;
			test_form(&f);
		}
	}
}

/* mov between rax and an address in the instruction */
static void
test_moffs(void)
{
	static const uint8_t ops[] = { 0xa0, 0xa1, 0xa2, 0xa3 };

	for (int n = 0; n < 4000 && failures < 20; n++) {
		uint8_t insn[16];
		int len = 0, alen = 8;
		uint64_t target = (uint64_t)insn_mmio + rnd() % 4000;
		bool again;

		if (rnd() % 4 == 0) {
			insn[len++] = 0x67;
			alen = 4;
		}
		if (rnd() % 4 == 0)
			insn[len++] = 0x66;
		if (rnd() % 2)
			insn[len++] = (uint8_t)(0x40 | rnd() % 16);
		insn[len++] = ops[rnd() % sizeof(ops)];
		memcpy(insn + len, &target, 8);
		len += alen;
		rnd_cpu();
		native = emulated = start;
		insn_native(&native, insn, len);
		if (!insn_emulate(&emulated, &env, insn, len, target, target, &again)) {
			failures++;
			fprintf(stderr, "mov moffs %02x not emulated\n", insn[len - alen - 1]);
		} else
			compare("mov moffs", insn, len, 0);
	}
}

static void
test_strings(void)
{
	for (int n = 0; n < 10000 && failures < 20; n++) {
		uint8_t insn[16];
		int len = 0, alen = 8, op, count = 1;
		uint64_t mmio = (uint64_t)insn_mmio, ram = (uint64_t)insn_ram, src, dst;
		bool again;

		rnd_cpu();
		if (rnd() % 4 == 0) {
			insn[len++] = 0x67;
			alen = 4;
		}
		if (rnd() % 4 == 0)
			insn[len++] = 0x66;
		if (rnd() % 2) {
			insn[len++] = 0xf3;
			count = 1 + (int)(rnd() % 6);
			start.r[RCX] = (uint64_t)count | (alen == 4 ? rnd() << 32 : 0);
		}
		if (rnd() % 3 == 0)
			insn[len++] = 0x48;
		op = (int)(rnd() % 4);
		insn[len++] = (uint8_t)((op & 2 ? 0xaa : 0xa4) | (op & 1));
		if (rnd() % 2)
			start.rflags |= PSL_D;
		src = (rnd() % 2 && !(op & 2) ? mmio : ram) + 512 + rnd() % 1024;
		dst = (src < ram && !(op & 2) && rnd() % 2 ? ram : mmio) + 2048 + rnd() % 1024;
		start.r[RSI] = src;
		start.r[RDI] = dst;
		native = emulated = start;
		insn_native(&native, insn, len);
		for (int i = 0; i < 10; i++) {
			uint64_t gpa = !(op & 2) && src < ram ? emulated.r[RSI] : emulated.r[RDI];

			CHECK(insn_emulate(&emulated, &env, insn, len, gpa, gpa, &again));
			CHECK(env.faults == 0);
			if (!again)
				break;
			CHECK(i + 1 < count);
		}
		compare(op & 2 ? "stos" : "movs", insn, len, 0);
	}
}

int
main(void)
{
	env.paging = (struct vm_guest_paging){ .cpu_mode = CPU_MODE_64BIT, .paging_mode = PAGING_MODE_FLAT };
	env.cr0 = 0x80000031;
	RUN(test_forms());
	RUN(test_arithmetic());
	RUN(test_moffs());
	RUN(test_strings());
	return (failures != 0);
}
