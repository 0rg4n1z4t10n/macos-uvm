#include "interp.h"
#include "x87.h"
#include <setjmp.h>
#include <string.h>

typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;
typedef __uint128_t u128;
typedef __int128_t s128;

#define CF (1ull << 0)
#define PF (1ull << 2)
#define AF (1ull << 4)
#define ZF (1ull << 6)
#define SF (1ull << 7)
#define TF (1ull << 8)
#define IF (1ull << 9)
#define DF (1ull << 10)
#define OF (1ull << 11)
#define IOPL (3ull << 12)
#define NT (1ull << 14)
#define RF (1ull << 16)
#define VM (1ull << 17)
#define AC (1ull << 18)
#define VIF (1ull << 19)
#define VIP (1ull << 20)
#define ID (1ull << 21)
#define ARITH (CF | PF | AF | ZF | SF | OF)
#define CR0_PE 1ull
#define CR0_TS 8ull
#define CR0_EM 4ull
#define CR0_PG (1ull << 31)
#define CR0_WP (1ull << 16)
#define CR4_PSE (1ull << 4)
#define CR4_PAE (1ull << 5)
#define CR4_PCE (1ull << 8)
#define CR4_PCIDE (1ull << 17)
#define CR4_OSXSAVE (1ull << 18)
#define EFER_SCE 1ull
#define EFER_LME (1ull << 8)
#define EFER_LMA (1ull << 10)
#define EFER_NXE (1ull << 11)
#define PTE_ADDRESS 0x000ffffffffff000ull

enum { UD = 6, NM = 7, DOUBLE = 8, TS = 10, NP = 11, SS_FAULT = 12, GP = 13, PAGE = 14 };
enum { GIVE_UP = 1, FAULT };
enum { READ, WRITE, EXEC };

struct cpu {
	struct x86_state *old, s;
	const struct x86_env *env;
	jmp_buf out;
	int vector;
	bool has_error;
	u32 error;
	int mode;		/* 16, 32 or 64 */
	u64 start;
	int opsize, adsize;
	u8 rex, rep, seg_override;
	bool lock, has_rex, op16;
	int length;
	u8 mod, reg, rm;
	bool rm_mem;
	u64 ea;			/* linear */
	u64 offset;
};

static _Noreturn void
fault(struct cpu *c, int vector, bool has_error, u32 error)
{
	c->vector = vector;
	c->has_error = has_error;
	c->error = error;
	longjmp(c->out, FAULT);
}

static _Noreturn void gp(struct cpu *c, u32 error) { fault(c, GP, true, error); }
static _Noreturn void ud(struct cpu *c) { fault(c, UD, false, 0); }
static _Noreturn void unknown(struct cpu *c) { longjmp(c->out, GIVE_UP); }

static u64 mask(int size) { return size == 8 ? ~0ull : (1ull << size * 8) - 1; }
static u64 top(int size) { return 1ull << (size * 8 - 1); }
static s128 sext(u64 v, int size) { return size == 8 ? (int64_t)v : size == 4 ? (int32_t)v : size == 2 ? (int16_t)v : (int8_t)v; }
static bool long_mode(const struct x86_state *s) { return s->efer & EFER_LMA; }

static int
mode_of(const struct x86_state *s)
{
	if (long_mode(s) && (s->seg[X_CS].access & X_SEG_L))
		return 64;
	return s->seg[X_CS].access & X_SEG_DB && (s->cr0 & CR0_PE) ? 32 : 16;
}

/* Memory */

static bool
read_entry(const struct x86_env *env, u64 gpa, int size, u64 *entry)
{
	void *p = env->memory(env->arg, gpa, (u32)size);

	*entry = 0;
	if (p != NULL)
		memcpy(entry, p, (size_t)size);
	return p != NULL;
}

/* Returns the page fault's error code, or -1. */
static int
walk(struct x86_state *s, const struct x86_env *env, u64 va, int access, bool user, bool mark, u64 *gpa)
{
	bool pae = s->cr4 & CR4_PAE, lm = long_mode(s), nxe = s->efer & EFER_NXE;
	int levels = lm ? 4 : pae ? 3 : 2, size = pae ? 8 : 4, bits = pae ? 9 : 10;
	int code = (access == WRITE ? 2 : 0) | (user ? 4 : 0) | (access == EXEC && nxe && pae ? 16 : 0);
	u64 table = s->cr3 & (lm ? PTE_ADDRESS : pae ? 0xffffffe0 : 0xfffff000), e = 0, at = 0;
	bool may_write = true, may_user = true, may_exec = true, leaf = false;
	int shift = 0;

	if (!(s->cr0 & CR0_PG)) {
		*gpa = va;
		return -1;
	}
	for (int l = levels - 1; l >= 0; l--) {
		shift = 12 + bits * l;
		at = table + (va >> shift & (l == 2 && !lm ? 3 : (1u << bits) - 1)) * (u64)size;
		if (!read_entry(env, at, size, &e) || !(e & 1))
			return code;
		if (l != 2 || lm)
			may_write &= e >> 1 & 1, may_user &= e >> 2 & 1;
		if (pae && nxe)
			may_exec &= !(e >> 63);
		leaf = l == 0 || ((e & 0x80) && (l == 1 || (l == 2 && lm)) && (pae || (s->cr4 & CR4_PSE)));
		if (mark && (l != 2 || lm)) {
			u64 want = e | 0x20 | (leaf && access == WRITE ? 0x40 : 0);
			if (leaf && ((access == WRITE && !may_write && (user || (s->cr0 & CR0_WP))) || (user && !may_user) || (access == EXEC && !may_exec)))
				return code | 1;
			if (want != e) {
				memcpy(env->memory(env->arg, at, (u32)size), &want, (size_t)size);
				env->written(env->arg, at, (u32)size);
			}
		}
		if (leaf)
			break;
		table = e & (pae ? PTE_ADDRESS : 0xfffff000);
	}
	if ((access == WRITE && !may_write && (user || (s->cr0 & CR0_WP))) || (user && !may_user) || (access == EXEC && !may_exec))
		return code | 1;
	*gpa = (e & (pae ? PTE_ADDRESS : 0xfffff000) & ~((1ull << shift) - 1)) | (va & ((1ull << shift) - 1));
	return -1;
}

bool
x86_translate(struct x86_state *s, const struct x86_env *env, u64 va, u64 *gpa)
{
	return walk(s, env, va, READ, false, false, gpa) < 0;
}

static void
move(struct cpu *c, u64 va, void *data, u32 size, int access, bool user)
{
	u8 *p = data, *host;
	u64 gpa[2], value;
	u32 first = 4096 - (va & 4095), n;
	int code, parts;

	if (first > size)
		first = size;
	if (c->mode != 64)
		va = (u32)va;
	parts = first < size ? 2 : 1;
	for (int i = 0; i < parts; i++) {
		u64 at = i == 0 ? va : c->mode == 64 ? va + first : (u32)(va + first);
		if (c->mode == 64 && (u64)((int64_t)(at << 16) >> 16) != at)
			gp(c, 0);
		if ((code = walk(&c->s, c->env, at, access, user, true, &gpa[i])) >= 0) {
			c->s.cr2 = at;
			c->old->cr2 = at;
			fault(c, PAGE, true, (u32)code);
		}
	}
	for (int i = 0; i < parts; i++, p += n) {
		n = i == 0 ? first : size - first;
		if ((host = c->env->memory(c->env->arg, gpa[i], n)) != NULL) {
			if (access == WRITE) {
				if (n == 8 && !((uintptr_t)host & 7)) {
					memcpy(&value, p, 8);
					__atomic_store_n((u64 *)(void *)host, value, __ATOMIC_RELEASE);
				} else {
					memcpy(host, p, n);
				}
				c->env->written(c->env->arg, gpa[i], n);
			} else {
				memcpy(p, host, n);
			}
			continue;
		}
		if (access == EXEC)
			unknown(c);
		for (u32 done = 0; done < n;) {
			u32 part = n - done >= 8 ? 8 : n - done >= 4 ? 4 : n - done >= 2 ? 2 : 1;
			value = 0;
			if (access == WRITE)
				memcpy(&value, p + done, part);
			c->env->device(c->env->arg, gpa[i] + done, access == WRITE, part, &value);
			if (access == READ)
				memcpy(p + done, &value, part);
			done += part;
		}
	}
}

static u64
load(struct cpu *c, u64 va, int size)
{
	u64 v = 0;

	move(c, va, &v, (u32)size, READ, c->s.cpl == 3);
	return v;
}

static void
store(struct cpu *c, u64 va, u64 v, int size)
{
	move(c, va, &v, (u32)size, WRITE, c->s.cpl == 3);
}

static u64
load_system(struct cpu *c, u64 va, int size)
{
	u64 v = 0;

	move(c, va, &v, (u32)size, READ, false);
	return v;
}

static u64
fetch(struct cpu *c, int size)
{
	u64 v = 0, at = c->s.rip;

	if (c->mode != 64)
		at = (u32)(c->s.seg[X_CS].base + at);
	if ((c->length += size) > 15)
		gp(c, 0);
	move(c, at, &v, (u32)size, EXEC, c->s.cpl == 3);
	c->s.rip += (u64)size;
	if (c->mode != 64)
		c->s.rip = c->mode == 32 ? (u32)c->s.rip : (u16)c->s.rip;
	return v;
}

static u64 imm(struct cpu *c, int size) { return (u64)(size == 8 ? sext(fetch(c, 4), 4) : sext(fetch(c, size), size)) & mask(size); }

/* Registers and operands */

static u64
get_reg(struct cpu *c, int r, int size)
{
	if (size == 1 && !c->has_rex && r >= 4 && r < 8)
		return c->s.gpr[r - 4] >> 8 & 0xff;
	return c->s.gpr[r] & mask(size);
}

static void
set_reg(struct cpu *c, int r, u64 v, int size)
{
	u64 *g = &c->s.gpr[r];

	if (size == 1 && !c->has_rex && r >= 4 && r < 8) {
		g = &c->s.gpr[r - 4];
		*g = (*g & ~0xff00ull) | (v & 0xff) << 8;
	} else if (size >= 4) {
		*g = v & mask(size);
	} else {
		*g = (*g & ~mask(size)) | (v & mask(size));
	}
}

static u64
linear(struct cpu *c, int seg, u64 offset)
{
	if (c->mode == 64)
		return seg == X_FS || seg == X_GS ? c->s.seg[seg].base + offset : offset;
	return (u32)(c->s.seg[seg].base + offset);
}

static void
modrm(struct cpu *c)
{
	u8 b = (u8)fetch(c, 1), sib;
	int seg = X_DS;
	u64 at = 0;

	c->mod = b >> 6;
	c->reg = (b >> 3 & 7) | (c->rex & 4) << 1;
	c->rm = b & 7;
	c->rm_mem = c->mod != 3;
	if (!c->rm_mem) {
		c->rm |= (c->rex & 1) << 3;
		return;
	}
	if (c->adsize == 2) {
		static const int first[8] = { X_RBX, X_RBX, X_RBP, X_RBP, X_RSI, X_RDI, X_RBP, X_RBX };
		if (c->mod == 0 && c->rm == 6) {
			at = fetch(c, 2);
		} else {
			at = c->s.gpr[first[c->rm]];
			if (c->rm < 4)
				at += c->s.gpr[c->rm & 1 ? X_RDI : X_RSI];
			if (c->rm == 2 || c->rm == 3 || c->rm == 6)
				seg = X_SS;
			at += c->mod == 1 ? (u64)sext(fetch(c, 1), 1) : c->mod == 2 ? fetch(c, 2) : 0;
		}
		at &= 0xffff;
	} else {
		bool rip = false;
		int disp = c->mod == 1 ? 1 : c->mod == 2 ? 4 : 0;
		if (c->rm == 4) {
			sib = (u8)fetch(c, 1);
			int index = (sib >> 3 & 7) | (c->rex & 2) << 2, base = (sib & 7) | (c->rex & 1) << 3;
			if ((sib & 7) == 5 && c->mod == 0)
				disp = 4;
			else
				at = c->s.gpr[base], seg = base == X_RSP || base == X_RBP ? X_SS : X_DS;
			if (index != 4)
				at += c->s.gpr[index] << (sib >> 6);
		} else if (c->rm == 5 && c->mod == 0) {
			disp = 4;
			rip = c->mode == 64;
		} else {
			at = c->s.gpr[c->rm | (c->rex & 1) << 3];
			seg = c->rm == X_RBP && !(c->rex & 1) ? X_SS : X_DS;
		}
		if (disp)
			at += (u64)sext(fetch(c, disp), disp);
		if (rip)
			c->ea = 1;	/* the instruction's end is only known after the immediate */
		if (c->adsize == 4 && !rip)
			at = (u32)at;
		if (rip) {
			c->offset = at;
			c->ea = ~0ull;
			return;
		}
	}
	if (c->seg_override != 0xff)
		seg = c->seg_override;
	c->offset = at;
	c->ea = linear(c, seg, at);
}

/* After the last immediate: AT_RIP operands count from the next instruction. */
static u64
ea(struct cpu *c, int immediate)
{
	if (c->mode == 64 && c->mod == 0 && c->rm == 5 && c->adsize != 2) {
		u64 at = c->s.rip + (u64)immediate + c->offset;
		if (c->adsize == 4)
			at = (u32)at;
		return c->seg_override != 0xff ? linear(c, c->seg_override, at) : at;
	}
	return c->ea;
}

static u64 get_rm(struct cpu *c, int size, int immediate) { return c->rm_mem ? load(c, ea(c, immediate), size) : get_reg(c, c->rm, size); }

static void
set_rm(struct cpu *c, u64 v, int size, int immediate)
{
	if (c->rm_mem)
		store(c, ea(c, immediate), v, size);
	else
		set_reg(c, c->rm, v, size);
}

/* Flags */

static void
flag(struct cpu *c, u64 f, bool on)
{
	c->s.rflags = on ? c->s.rflags | f : c->s.rflags & ~f;
}

static void
result_flags(struct cpu *c, u64 r, int size)
{
	r &= mask(size);
	flag(c, ZF, r == 0);
	flag(c, SF, r & top(size));
	flag(c, PF, !(__builtin_popcountll(r & 0xff) & 1));
}

enum { ADD, OR, ADC, SBB, AND, SUB, XOR, CMP };

static u64
alu(struct cpu *c, int op, u64 a, u64 b, int size)
{
	u64 carry = (op == ADC || op == SBB) && (c->s.rflags & CF), r;

	a &= mask(size);
	b &= mask(size);
	switch (op) {
	case ADD: case ADC:
		r = a + b + carry;
		flag(c, CF, (u128)a + b + carry > mask(size));
		flag(c, OF, ~(a ^ b) & (a ^ r) & top(size));
		flag(c, AF, (a ^ b ^ r) & 0x10);
		break;
	case SUB: case SBB: case CMP:
		r = a - b - carry;
		flag(c, CF, (u128)b + carry > a);
		flag(c, OF, (a ^ b) & (a ^ r) & top(size));
		flag(c, AF, (a ^ b ^ r) & 0x10);
		break;
	default:
		r = op == OR ? a | b : op == AND ? a & b : a ^ b;
		flag(c, CF | OF | AF, false);
	}
	result_flags(c, r, size);
	return r & mask(size);
}

static u64
increment(struct cpu *c, u64 a, bool down, int size)
{
	bool carry = c->s.rflags & CF;
	u64 r = alu(c, down ? SUB : ADD, a, 1, size);

	flag(c, CF, carry);
	return r;
}

static u64
shift(struct cpu *c, int op, u64 a, u32 count, int size)
{
	int bits = size * 8;
	bool carry = c->s.rflags & CF;
	u64 r;

	a &= mask(size);
	count &= size == 8 ? 63 : 31;
	if (count == 0)
		return a;
	switch (op) {
	case 0: case 1: {
		u32 n = count % (u32)bits;
		if (op == 0) {
			r = n ? a << n | a >> (bits - (int)n) : a;
			carry = r & 1;
		} else {
			r = n ? a >> n | a << (bits - (int)n) : a;
			carry = r & top(size);
		}
		r &= mask(size);
		flag(c, CF, carry);
		flag(c, OF, op == 0 ? !(r & top(size)) != !carry : !(r & top(size)) != !(r & top(size) >> 1));
		return r;
	}
	case 2: case 3: {
		u128 wide = (u128)a | (u128)carry << bits;
		u32 n = count % (u32)(bits + 1);
		u128 all = ((u128)1 << bits << 1) - 1;
		if (op == 3)
			flag(c, OF, !(a & top(size)) != !carry);
		if (n)
			wide = (op == 2 ? wide << n | wide >> (bits + 1 - (int)n) : wide >> n | wide << (bits + 1 - (int)n)) & all;
		r = (u64)wide & mask(size);
		carry = wide >> bits & 1;
		flag(c, CF, carry);
		if (op == 2)
			flag(c, OF, !(r & top(size)) != !carry);
		return r;
	}
	case 4: case 6:
		carry = count <= (u32)bits && (a >> (bits - (int)count) & 1);
		r = count >= (u32)bits ? 0 : a << count & mask(size);
		flag(c, OF, !(r & top(size)) != !carry);
		break;
	case 5:
		carry = count <= (u32)bits && (a >> (count - 1) & 1);
		r = count >= (u32)bits ? 0 : a >> count;
		flag(c, OF, a & top(size));
		break;
	default: {
		s128 v = sext(a, size);
		carry = v >> (count - 1) & 1;
		r = (u64)(v >> count) & mask(size);
		flag(c, OF, false);
	}
	}
	flag(c, CF, carry);
	flag(c, AF, false);
	result_flags(c, r, size);
	return r;
}

static bool
condition(struct cpu *c, int cc)
{
	u64 f = c->s.rflags;
	bool r;

	switch (cc >> 1) {
	case 0: r = f & OF; break;
	case 1: r = f & CF; break;
	case 2: r = f & ZF; break;
	case 3: r = f & (CF | ZF); break;
	case 4: r = f & SF; break;
	case 5: r = f & PF; break;
	case 6: r = !(f & SF) != !(f & OF); break;
	default: r = (f & ZF) || !(f & SF) != !(f & OF); break;
	}
	return r != (cc & 1);
}

/* Stack */

static int stack_size(struct cpu *c) { return c->mode == 64 ? 8 : c->s.seg[X_SS].access & X_SEG_DB && (c->s.cr0 & CR0_PE) ? 4 : 2; }
static int word(struct cpu *c) { return c->mode == 64 ? (c->op16 && !(c->rex & 8) ? 2 : 8) : c->opsize; }

static void
move_sp(struct cpu *c, u64 by)
{
	bool rex = c->has_rex;

	c->has_rex = true;
	set_reg(c, X_RSP, c->s.gpr[X_RSP] + by, stack_size(c));
	c->has_rex = rex;
}

static void
push(struct cpu *c, u64 v, int size)
{
	u64 sp = (c->s.gpr[X_RSP] - (u64)size) & mask(stack_size(c));

	store(c, linear(c, X_SS, sp), v, size);
	move_sp(c, -(u64)size);
}

static u64
pop(struct cpu *c, int size)
{
	u64 v = load(c, linear(c, X_SS, c->s.gpr[X_RSP] & mask(stack_size(c))), size);

	move_sp(c, (u64)size);
	return v;
}

/* Segments */

static u64
descriptor(struct cpu *c, u16 sel, int bad, u64 *high)
{
	u64 base = sel & 4 ? c->s.ldt.base : c->s.gdt.base, d;
	u32 limit = sel & 4 ? c->s.ldt.limit : c->s.gdt.limit;

	if ((u32)(sel | 7) > limit)
		fault(c, bad, true, sel & ~3u);
	d = load_system(c, base + (sel & ~7u), 8);
	if (high != NULL)
		*high = load_system(c, base + (sel & ~7u) + 8, 8);
	return d;
}

static struct x86_seg
unpack(u16 sel, u64 d)
{
	struct x86_seg g = {
		.sel = sel, .base = (d >> 16 & 0xffffff) | (d >> 32 & 0xff000000),
		.limit = (u32)((d & 0xffff) | (d >> 32 & 0xf0000)), .access = (u32)(d >> 40 & 0xf0ff),
	};

	if (g.access & 0x8000)
		g.limit = g.limit << 12 | 0xfff;
	return g;
}

static void
load_seg(struct cpu *c, int which, u16 sel)
{
	struct x86_seg *g = &c->s.seg[which];
	u32 type;

	if (!(c->s.cr0 & CR0_PE) || (c->s.rflags & VM)) {
		g->sel = sel;
		g->base = (u64)sel << 4;
		g->limit = 0xffff;
		g->access = 0x93;
		return;
	}
	if ((sel & ~3) == 0) {
		if (which == X_SS && (c->mode != 64 || c->s.cpl == 3))
			gp(c, 0);
		*g = (struct x86_seg){ .sel = sel, .access = X_SEG_UNUSABLE };
		return;
	}
	*g = unpack(sel, descriptor(c, sel, GP, NULL));
	type = g->access & 0x1f;
	if (!(type & 0x10) || (which == X_SS ? (type & 0xa) != 2 || (g->access >> 5 & 3) != c->s.cpl || (sel & 3) != c->s.cpl : (type & 0xa) == 8))
		gp(c, sel & ~3u);
	if (!(g->access & 0x80))
		fault(c, which == X_SS ? SS_FAULT : NP, true, sel & ~3u);
	g->access |= 1;
}

/* CS for a far jump, call, return or handler; the caller sets rip. */
static void
load_cs(struct cpu *c, u16 sel, u32 cpl)
{
	struct x86_seg g;

	if (!(c->s.cr0 & CR0_PE) || (c->s.rflags & VM)) {
		c->s.seg[X_CS] = (struct x86_seg){ .sel = sel, .base = (u64)sel << 4, .limit = 0xffff, .access = 0x9b };
		return;
	}
	if ((sel & ~3) == 0)
		gp(c, 0);
	g = unpack(sel, descriptor(c, sel, GP, NULL));
	if ((g.access & 0x18) != 0x18) {
		if (g.access & 0x10)
			gp(c, sel & ~3u);
		unknown(c);		/* gates */
	}
	if (!(g.access & 0x80))
		fault(c, NP, true, sel & ~3u);
	if (long_mode(&c->s) && (g.access & X_SEG_L) && (g.access & X_SEG_DB))
		gp(c, sel & ~3u);
	g.access |= 1;
	g.sel = (u16)((sel & ~3) | cpl);
	c->s.seg[X_CS] = g;
	c->s.cpl = cpl;
	c->mode = mode_of(&c->s);
}

static void
branch(struct cpu *c, u64 to)
{
	if (c->mode == 64) {
		if (c->op16)
			to = (u16)to;
		if ((u64)((int64_t)(to << 16) >> 16) != to)
			gp(c, 0);
		c->s.rip = to;
	} else {
		c->s.rip = c->opsize == 2 ? (u16)to : (u32)to;
	}
}

/* Interrupts and faults */

static void
enter_handler(struct cpu *c, int vector, bool has_error, u32 error, bool software)
{
	struct x86_state *s = &c->s;
	u32 code = (u32)vector * 8 + 2 + !software;
	u64 rip = s->rip, rflags = s->rflags, rsp = s->gpr[X_RSP], gate, high = 0, target;
	struct x86_seg cs = s->seg[X_CS], ss = s->seg[X_SS];
	u32 cpl = s->cpl, type, new_cpl;
	int size;

	if (!(s->cr0 & CR0_PE)) {
		u64 entry = load_system(c, s->idt.base + (u64)vector * 4, 4);
		push(c, rflags, 2);
		push(c, cs.sel, 2);
		push(c, rip, 2);
		load_cs(c, (u16)(entry >> 16), 0);
		s->rip = (u16)entry;
		s->rflags &= ~(IF | TF | AC);
		return;
	}
	size = long_mode(s) ? 16 : 8;
	if ((u32)(vector * size + size - 1) > s->idt.limit)
		gp(c, code);
	gate = load_system(c, s->idt.base + (u64)(vector * size), 8);
	if (size == 16)
		high = load_system(c, s->idt.base + (u64)(vector * size) + 8, 8);
	type = gate >> 40 & 0x1f;
	if ((type & 0x1e) != 0xe && ((type & 0x1e) != 6 || size == 16))
		gp(c, code);
	if (software && (gate >> 45 & 3) < cpl)
		gp(c, code);
	if (!(gate >> 47 & 1))
		fault(c, NP, true, code);
	target = (gate & 0xffff) | (gate >> 32 & 0xffff0000) | high << 32;
	if (type < 0xe)
		target &= 0xffff;
	u64 d = descriptor(c, (u16)(gate >> 16), GP, NULL);
	new_cpl = d >> 42 & 1 ? cpl : d >> 45 & 3;
	if (size == 16) {
		u32 ist = gate >> 32 & 7;
		if (ist != 0)
			rsp = load_system(c, s->tr.base + 0x24 + (u64)(ist - 1) * 8, 8);
		else if (new_cpl < cpl)
			rsp = load_system(c, s->tr.base + 4 + (u64)new_cpl * 8, 8);
		load_cs(c, (u16)(gate >> 16), new_cpl);
		if (new_cpl < cpl)
			s->seg[X_SS] = (struct x86_seg){ .sel = (u16)new_cpl, .access = X_SEG_UNUSABLE };
		u64 frame[6] = { error, rip, cs.sel, rflags, s->gpr[X_RSP], ss.sel };
		rsp &= ~15ull;
		rsp -= has_error ? 48 : 40;
		move(c, rsp, frame + !has_error, has_error ? 48 : 40, WRITE, false);
		s->gpr[X_RSP] = rsp;
	} else {
		int w = type < 0xe ? 2 : 4;
		if (new_cpl < cpl) {
			u64 esp = load_system(c, s->tr.base + 4 + new_cpl * 8, 4);
			u16 sel = (u16)load_system(c, s->tr.base + 8 + new_cpl * 8, 2);
			s->cpl = new_cpl;
			load_seg(c, X_SS, sel);
			s->gpr[X_RSP] = esp;
			push(c, ss.sel, w);
			push(c, rsp, w);
		}
		push(c, rflags, w);
		push(c, cs.sel, w);
		push(c, rip, w);
		if (has_error)
			push(c, error, w);
		load_cs(c, (u16)(gate >> 16), new_cpl);
	}
	s->rip = target;
	s->rflags &= ~(TF | NT | RF | VM | (type & 1 ? 0 : IF));
}

static int
class_of(int vector)
{
	return vector == PAGE ? 2 : vector == 0 || (vector >= TS && vector <= GP) ? 1 : 0;
}

enum x86_result
x86_deliver(struct x86_state *s, const struct x86_env *env, int vector, bool has_error, u32 error, bool software)
{
	struct cpu c = { .old = s, .env = env };
	volatile int now = vector, how;
	volatile bool with = has_error, soft = software;
	volatile u32 code = error;

	for (;;) {
		c.s = *s;
		c.mode = mode_of(s);
		c.opsize = c.mode == 16 ? 2 : 4;
		if ((how = setjmp(c.out)) == 0) {
			enter_handler(&c, now, with, code, soft);
			c.s.irq_shadow = false;
			*s = c.s;
			return X86_OK;
		}
		if (how == GIVE_UP)
			return X86_UNKNOWN;
		if (now == DOUBLE)
			return X86_TRIPLE_FAULT;
		if ((class_of(now) == 1 && class_of(c.vector) == 1) || (class_of(now) == 2 && class_of(c.vector) != 0))
			now = DOUBLE, with = true, code = 0;
		else
			now = c.vector, with = c.has_error, code = c.error;
		soft = false;
	}
}

static void
set_rflags(struct cpu *c, u64 v, int size, bool from_iret)
{
	u64 may = ARITH | TF | DF | NT | AC | ID;

	if (from_iret)
		may |= RF;
	if (c->s.cpl == 0)
		may |= IOPL | VIF | VIP;
	if (c->s.cpl <= (c->s.rflags >> 12 & 3))
		may |= IF;
	if (size == 2)
		may &= 0xffff;
	c->s.rflags = (c->s.rflags & ~may) | (v & may) | 2;
}

static void
iret(struct cpu *c)
{
	int size = c->mode == 64 ? (c->rex & 8 ? 8 : c->op16 ? 2 : 4) : c->opsize;
	bool from64 = c->mode == 64;
	u64 rip = pop(c, size), rsp, rflags;
	u16 cs = (u16)pop(c, size), ss;
	u32 cpl = c->s.cpl, to = cs & 3;

	rflags = pop(c, size);
	if (!(c->s.cr0 & CR0_PE)) {
		load_cs(c, cs, 0);
		set_rflags(c, rflags, size, true);
		c->s.rip = rip & (size == 2 ? 0xffff : 0xffffffff);
		return;
	}
	if ((c->s.rflags & NT) || (rflags & VM) || to < cpl)
		unknown(c);
	if (from64 || to > cpl) {
		rsp = pop(c, size);
		ss = (u16)pop(c, size);
		set_rflags(c, rflags, size, true);
		load_cs(c, cs, to);
		if ((ss & ~3) == 0 && c->mode == 64 && to != 3)
			c->s.seg[X_SS] = (struct x86_seg){ .sel = ss, .access = X_SEG_UNUSABLE };
		else
			load_seg(c, X_SS, ss);
		if (size == 2)
			c->s.gpr[X_RSP] = (c->s.gpr[X_RSP] & ~0xffffull) | (u16)rsp;
		else
			c->s.gpr[X_RSP] = size == 4 ? (u32)rsp : rsp;
		for (int i = 0; to > cpl && i < X_SEGS; i++)
			if (i != X_CS && i != X_SS && !(c->s.seg[i].access & X_SEG_UNUSABLE) && (c->s.seg[i].access >> 5 & 3) < to &&
			    (c->s.seg[i].access & 0x1c) != 0x1c)
				c->s.seg[i] = (struct x86_seg){ .access = X_SEG_UNUSABLE };
	} else {
		set_rflags(c, rflags, size, true);
		load_cs(c, cs, to);
	}
	c->s.rip = size == 2 ? (u16)rip : c->mode == 64 ? rip : (u32)rip;
}

/* System instructions */

static void
kernel_only(struct cpu *c)
{
	if (c->s.cpl != 0)
		gp(c, 0);
}

static void
set_cr(struct cpu *c, int n, u64 v)
{
	struct x86_state *s = &c->s;

	switch (n) {
	case 0:
		v |= 0x10;
		if ((v & CR0_PG) && !(v & CR0_PE))
			gp(c, 0);
		if ((v & CR0_PG) && !(s->cr0 & CR0_PG) && (s->efer & EFER_LME)) {
			if (!(s->cr4 & CR4_PAE))
				gp(c, 0);
			s->efer |= EFER_LMA;
		}
		if (!(v & CR0_PG))
			s->efer &= ~EFER_LMA;
		s->cr0 = v;
		break;
	case 2: s->cr2 = v; break;
	case 3: s->cr3 = long_mode(s) && (s->cr4 & CR4_PCIDE) ? v & ~(1ull << 63) : v; break;
	case 4: s->cr4 = v; break;
	case 8: s->cr8 = v & 15; break;
	default: ud(c);
	}
}

static bool
own_msr(struct x86_state *s, u32 msr, u64 **p)
{
	switch (msr) {
	case 0x174: *p = &s->sysenter_cs; break;
	case 0x175: *p = &s->sysenter_esp; break;
	case 0x176: *p = &s->sysenter_eip; break;
	case 0xc0000080: *p = &s->efer; break;
	case 0xc0000081: *p = &s->star; break;
	case 0xc0000082: *p = &s->lstar; break;
	case 0xc0000083: *p = &s->cstar; break;
	case 0xc0000084: *p = &s->sfmask; break;
	case 0xc0000100: *p = &s->seg[X_FS].base; break;
	case 0xc0000101: *p = &s->seg[X_GS].base; break;
	case 0xc0000102: *p = &s->kernel_gs_base; break;
	case 0xc0000103: *p = &s->tsc_aux; break;
	default: return false;
	}
	return true;
}

static void
msr(struct cpu *c, bool write)
{
	u32 n = (u32)c->s.gpr[X_RCX];
	u64 v = (u32)c->s.gpr[X_RAX] | c->s.gpr[X_RDX] << 32, *p;

	kernel_only(c);
	if (own_msr(&c->s, n, &p)) {
		if (write)
			*p = n == 0xc0000080 ? (v & ~EFER_LMA) | (*p & EFER_LMA) : v;
		v = *p;
	} else if (!c->env->msr(c->env->arg, n, write, &v)) {
		gp(c, 0);
	}
	if (!write) {
		c->s.gpr[X_RAX] = (u32)v;
		c->s.gpr[X_RDX] = v >> 32;
	}
}

static void
io_allowed(struct cpu *c, u16 port, int size)
{
	if (!(c->s.cr0 & CR0_PE) || c->s.cpl <= (c->s.rflags >> 12 & 3))
		return;
	(void)port, (void)size;
	gp(c, 0);
}

static void
in_out(struct cpu *c, u16 port, bool out, int size)
{
	u32 v = (u32)c->s.gpr[X_RAX] & (u32)mask(size);
	bool rex = c->has_rex;

	io_allowed(c, port, size);
	c->env->port(c->env->arg, port, out, (u32)size, &v);
	c->has_rex = true;
	if (!out)
		set_reg(c, X_RAX, v, size);
	c->has_rex = rex;
}

/* Most of a long copy or fill in one go: whole elements as far as both sides stay on their page. */
static void
string_bulk(struct cpu *c, bool copy, int size)
{
	u64 count = c->s.gpr[X_RCX] & mask(c->adsize), gpa, si = 0, di, room;
	bool user = c->s.cpl == 3;
	u8 *to, *from = NULL;

	di = linear(c, X_ES, c->s.gpr[X_RDI] & mask(c->adsize));
	room = 4096 - (di & 4095);
	if (copy) {
		si = linear(c, c->seg_override != 0xff ? c->seg_override : X_DS, c->s.gpr[X_RSI] & mask(c->adsize));
		if (4096 - (si & 4095) < room)
			room = 4096 - (si & 4095);
	}
	if (count > room / (u64)size)
		count = room / (u64)size;
	if (count < 2 || (c->s.rflags & DF) || c->adsize == 2)
		return;
	if (copy && (walk(&c->s, c->env, si, READ, user, true, &gpa) >= 0 || (from = c->env->memory(c->env->arg, gpa, (u32)count * (u32)size)) == NULL))
		return;
	if (walk(&c->s, c->env, di, WRITE, user, true, &gpa) >= 0 || (to = c->env->memory(c->env->arg, gpa, (u32)count * (u32)size)) == NULL)
		return;
	if (copy && to > from && to < from + count * (u64)size)
		return;
	if (copy)
		memmove(to, from, count * (u64)size);
	else if (size == 1)
		memset(to, (int)c->s.gpr[X_RAX], count);
	else
		for (u64 i = 0; i < count; i++)
			memcpy(to + i * (u64)size, &c->s.gpr[X_RAX], (size_t)size);
	c->env->written(c->env->arg, gpa, (u32)count * (u32)size);
	if (copy)
		set_reg(c, X_RSI, c->s.gpr[X_RSI] + count * (u64)size, c->adsize);
	set_reg(c, X_RDI, c->s.gpr[X_RDI] + count * (u64)size, c->adsize);
	set_reg(c, X_RCX, c->s.gpr[X_RCX] - count, c->adsize);
}

/* One element of a string instruction, or a page of them. True when it's the last. */
static bool
string(struct cpu *c, u8 op)
{
	int size = op & 1 ? c->opsize : 1;
	u64 step = c->s.rflags & DF ? -(u64)size : (u64)size, count = c->s.gpr[X_RCX] & mask(c->adsize), a, b, si, di;
	bool compares = op == 0xa6 || op == 0xa7 || op == 0xae || op == 0xaf, from = (op & 0xfe) == 0xa4 || (op & 0xfe) == 0xa6 || (op & 0xfe) == 0xac || (op & 0xfe) == 0x6e;
	bool to = !from || (op & 0xfe) == 0xa4 || (op & 0xfe) == 0xa6, rex = c->has_rex;
	u32 v;

	if (c->rep && ((op & 0xfe) == 0xa4 || (op & 0xfe) == 0xaa)) {
		string_bulk(c, (op & 0xfe) == 0xa4, size);
		c->old->gpr[X_RSI] = c->s.gpr[X_RSI], c->old->gpr[X_RDI] = c->s.gpr[X_RDI], c->old->gpr[X_RCX] = c->s.gpr[X_RCX];
		count = c->s.gpr[X_RCX] & mask(c->adsize);
	}
	if (c->rep && count == 0)
		return true;
	if (size == 8 && (op & 0xf0) == 0x60)
		size = 4, step = c->s.rflags & DF ? -4ull : 4;
	si = linear(c, c->seg_override != 0xff ? c->seg_override : X_DS, c->s.gpr[X_RSI] & mask(c->adsize));
	di = linear(c, X_ES, c->s.gpr[X_RDI] & mask(c->adsize));
	c->has_rex = true;
	switch (op & 0xfe) {
	case 0xa4: store(c, di, load(c, si, size), size); break;
	case 0xa6: a = load(c, si, size); b = load(c, di, size); alu(c, CMP, a, b, size); break;
	case 0xaa: store(c, di, c->s.gpr[X_RAX], size); break;
	case 0xac: set_reg(c, X_RAX, load(c, si, size), size); break;
	case 0xae: alu(c, CMP, get_reg(c, X_RAX, size), load(c, di, size), size); break;
	case 0x6c:
		io_allowed(c, (u16)c->s.gpr[X_RDX], size);
		v = 0;
		c->env->port(c->env->arg, (u16)c->s.gpr[X_RDX], false, (u32)size, &v);
		store(c, di, v, size);
		break;
	default:
		io_allowed(c, (u16)c->s.gpr[X_RDX], size);
		v = (u32)load(c, si, size);
		c->env->port(c->env->arg, (u16)c->s.gpr[X_RDX], true, (u32)size, &v);
	}
	if (from)
		set_reg(c, X_RSI, c->s.gpr[X_RSI] + step, c->adsize);
	if (to)
		set_reg(c, X_RDI, c->s.gpr[X_RDI] + step, c->adsize);
	if (!c->rep) {
		c->has_rex = rex;
		return true;
	}
	set_reg(c, X_RCX, count - 1, c->adsize);
	c->has_rex = rex;
	return count == 1 || (compares && !(c->s.rflags & ZF) == (c->rep == 0xf3));
}

/* fxsave's 512 bytes, also the start of an XSAVE area. */
static void
fx_out(const struct x86_state *s, u8 *b, bool sse)
{
	u16 fsw = (u16)((s->fsw & ~0x3800) | s->fp_top << 11);

	memcpy(b, &s->fcw, 2);
	memcpy(b + 2, &fsw, 2);
	b[4] = s->fp_tags;
	memcpy(b + 6, &s->fop, 2);
	memcpy(b + 8, &s->fip, 8);
	memcpy(b + 16, &s->fdp, 8);
	memcpy(b + 24, &s->mxcsr, 4);
	memcpy(b + 28, &(u32){ 0xffff }, 4);
	for (int i = 0; i < 8; i++) {
		int p = (s->fp_top + i) & 7;
		memcpy(b + 32 + 16 * i, &s->mm[p], 8);
		memcpy(b + 40 + 16 * i, &s->fp_exp[p], 2);
	}
	if (sse)
		memcpy(b + 160, s->xmm, 256);
}

static void
fx_in(struct x86_state *s, const u8 *b, bool sse)
{
	memcpy(&s->fcw, b, 2);
	memcpy(&s->fsw, b + 2, 2);
	s->fp_top = s->fsw >> 11 & 7;
	s->fsw &= ~0x3800;
	s->fp_tags = b[4];
	memcpy(&s->fop, b + 6, 2);
	memcpy(&s->fip, b + 8, 8);
	memcpy(&s->fdp, b + 16, 8);
	memcpy(&s->mxcsr, b + 24, 4);
	for (int i = 0; i < 8; i++) {
		int p = (s->fp_top + i) & 7;
		memcpy(&s->mm[p], b + 32 + 16 * i, 8);
		memcpy(&s->fp_exp[p], b + 40 + 16 * i, 2);
	}
	if (sse)
		memcpy(s->xmm, b + 160, 256);
}

static void
needs_fpu(struct cpu *c)
{
	if (c->s.cr0 & (CR0_TS | CR0_EM))
		fault(c, NM, false, 0);
}

static void
group_ae(struct cpu *c)
{
	u8 area[512] = { 0 };
	bool sse = c->mode == 64 || (c->s.cr4 & 0x200);

	modrm(c);
	if (!c->rm_mem) {
		if ((c->reg & 7) < 5)
			ud(c);
		return;		/* lfence, mfence, sfence */
	}
	switch (c->reg & 7) {
	case 0:
		needs_fpu(c);
		if (ea(c, 0) & 15)
			gp(c, 0);
		move(c, ea(c, 0), area, 512, READ, c->s.cpl == 3);
		fx_out(&c->s, area, sse);
		move(c, ea(c, 0), area, 512, WRITE, c->s.cpl == 3);
		break;
	case 1:
		needs_fpu(c);
		if (ea(c, 0) & 15)
			gp(c, 0);
		move(c, ea(c, 0), area, 512, READ, c->s.cpl == 3);
		if (*(u32 *)(void *)(area + 24) & 0xffff0000)
			gp(c, 0);
		fx_in(&c->s, area, sse);
		break;
	case 2: {
		u32 v = (u32)load(c, ea(c, 0), 4);
		needs_fpu(c);
		if (v & 0xffff0000)
			gp(c, 0);
		c->s.mxcsr = v;
		break;
	}
	case 3: needs_fpu(c); store(c, ea(c, 0), c->s.mxcsr, 4); break;
	case 7: load(c, ea(c, 0), 1); break;
	default: unknown(c);
	}
}

/* lar, lsl, verr and verw: whether the program may see the segment of SEL, and what it is. */
enum { LAR, LSL, VERR, VERW };

static bool
visible(struct cpu *c, u16 sel, int what, struct x86_seg *g)
{
	static const u16 systems[2][2] = { { 0x1a3e, 0x0a0e }, { 0x1a04, 0x0a04 } };	/* the types that LAR and LSL take, also in long mode */
	const struct x86_table table = sel & 4 ? (struct x86_table){ c->s.ldt.base, c->s.ldt.limit } : c->s.gdt;
	u32 type, dpl;

	if ((sel & ~3) == 0 || (u32)(sel | 7) > table.limit)
		return false;
	*g = unpack(sel, load_system(c, table.base + (sel & ~7u), 8));
	type = g->access & 0xf, dpl = g->access >> 5 & 3;
	if (!(g->access & 0x10)) {
		if (what > LSL || !(systems[long_mode(&c->s)][what] >> type & 1))
			return false;
	} else if ((what == VERR && (type & 0xa) == 8) || (what == VERW && (type & 0xa) != 2)) {
		return false;
	}
	return (g->access & 0x1c) == 0x1c || (dpl >= c->s.cpl && dpl >= (sel & 3u));
}

static void
group_00(struct cpu *c)
{
	u64 d, high = 0;
	struct x86_seg g;
	u16 sel;
	int op;

	if (!(c->s.cr0 & CR0_PE))
		ud(c);
	modrm(c);
	op = c->reg & 7;
	switch (op) {
	case 0: case 1:
		set_rm(c, op ? c->s.tr.sel : c->s.ldt.sel, c->rm_mem ? 2 : c->opsize, 0);
		break;
	case 2: case 3:
		kernel_only(c);
		sel = (u16)get_rm(c, 2, 0);
		if ((sel & ~3) == 0) {
			if (op == 3)
				gp(c, 0);
			c->s.ldt = (struct x86_seg){ .sel = sel, .access = X_SEG_UNUSABLE };
			break;
		}
		if (sel & 4)
			gp(c, sel & ~3u);
		d = descriptor(c, sel, GP, long_mode(&c->s) ? &high : NULL);
		g = unpack(sel, d);
		g.base |= high << 32;
		if (op == 2 ? (g.access & 0x1f) != 2 : (g.access & 0x1d) != 9 && (g.access & 0x1d) != 1)
			gp(c, sel & ~3u);
		if (!(g.access & 0x80))
			fault(c, NP, true, sel & ~3u);
		if (op == 3) {
			u64 at = c->s.gdt.base + (sel & ~7u) + 5;
			u8 busy = (u8)(g.access |= 2);
			move(c, at, &busy, 1, WRITE, false);
			c->s.tr = g;
		} else {
			c->s.ldt = g;
		}
		break;
	case 4: case 5:
		sel = (u16)get_rm(c, 2, 0);
		flag(c, ZF, visible(c, sel, op == 4 ? VERR : VERW, &g));
		break;
	default: unknown(c);
	}
}

static void
group_01(struct cpu *c)
{
	struct x86_table *t;
	int wide = c->mode == 64 ? 8 : 4;
	u32 out[4];
	u64 v;

	modrm(c);
	if (!c->rm_mem) {
		switch ((c->reg & 7) << 3 | (c->rm & 7)) {
		case 020:	/* xgetbv */
			if (!(c->s.cr4 & CR4_OSXSAVE))
				ud(c);
			if ((u32)c->s.gpr[X_RCX] != 0)
				gp(c, 0);
			c->s.gpr[X_RAX] = (u32)c->s.xcr0;
			c->s.gpr[X_RDX] = c->s.xcr0 >> 32;
			return;
		case 021:
			if (!(c->s.cr4 & CR4_OSXSAVE))
				ud(c);
			v = (u32)c->s.gpr[X_RAX] | c->s.gpr[X_RDX] << 32;
			if (c->s.cpl != 0 || (u32)c->s.gpr[X_RCX] != 0 || !(v & 1) || (v & ~7ull) || (v & 6) == 4)
				gp(c, 0);
			c->s.xcr0 = v;
			return;
		case 070:
			if (c->mode != 64)
				ud(c);
			kernel_only(c);
			v = c->s.seg[X_GS].base;
			c->s.seg[X_GS].base = c->s.kernel_gs_base;
			c->s.kernel_gs_base = v;
			return;
		case 071:
			v = c->env->tsc(c->env->arg);
			c->s.gpr[X_RAX] = (u32)v;
			c->s.gpr[X_RDX] = v >> 32;
			c->s.gpr[X_RCX] = (u32)c->s.tsc_aux;
			return;
		}
		(void)out;
	}
	switch (c->reg & 7) {
	case 0: case 1:
		if (!c->rm_mem)
			ud(c);
		t = c->reg & 1 ? &c->s.idt : &c->s.gdt;
		store(c, ea(c, 0), t->limit, 2);
		store(c, ea(c, 0) + 2, t->base, wide);
		break;
	case 2: case 3:
		if (!c->rm_mem)
			ud(c);
		kernel_only(c);
		t = c->reg & 1 ? &c->s.idt : &c->s.gdt;
		v = load(c, ea(c, 0) + 2, wide);
		t->limit = (u32)load(c, ea(c, 0), 2);
		t->base = c->opsize == 2 && c->mode != 64 ? v & 0xffffff : v;
		break;
	case 4: set_rm(c, c->s.cr0, c->rm_mem ? 2 : c->opsize, 0); break;
	case 6:
		kernel_only(c);
		v = get_rm(c, 2, 0);
		set_cr(c, 0, (c->s.cr0 & ~0xeull) | (v & 0xf));
		break;
	case 7: kernel_only(c); break;
	default: ud(c);
	}
}

static void
bit(struct cpu *c, int op, u64 n, int immediate)
{
	int size = c->opsize, bits = size * 8;
	u64 at = 0, v, one;

	if (c->rm_mem) {
		at = ea(c, immediate);
		if (!immediate)
			at += (u64)((int64_t)sext(n, size) >> (size == 8 ? 6 : size == 4 ? 5 : 4)) * (u64)size;
		if (c->mode != 64)
			at = (u32)at;
		v = load(c, at, size);
	} else {
		v = get_reg(c, c->rm, size);
	}
	one = 1ull << (n & (u64)(bits - 1));
	flag(c, CF, v & one);
	if (op == 0)
		return;
	v = op == 1 ? v | one : op == 2 ? v & ~one : v ^ one;
	if (c->rm_mem)
		store(c, at, v, size);
	else
		set_reg(c, c->rm, v, size);
}

static void
double_shift(struct cpu *c, bool right, u32 count, int immediate)
{
	int size = c->opsize, bits = size * 8;
	u64 a = get_rm(c, size, immediate), b = get_reg(c, c->reg, size), r;
	bool carry;

	count &= size == 8 ? 63 : 31;
	if (count == 0) {
		if (!c->rm_mem)
			set_reg(c, c->rm, a, size);
		return;
	}
	if (count > (u32)bits)
		count %= 16;
	if (count == 0)
		count = 16;
	if (right) {
		r = (count == (u32)bits ? 0 : a >> count) | b << (bits - (int)count);
		carry = a >> (count - 1) & 1;
	} else {
		r = (count == (u32)bits ? 0 : a << count) | b >> (bits - (int)count);
		carry = a >> (bits - (int)count) & 1;
	}
	r &= mask(size);
	set_rm(c, r, size, immediate);
	flag(c, CF, carry);
	flag(c, OF, (a ^ r) & top(size));
	flag(c, AF, false);
	result_flags(c, r, size);
}

static void
group_f7(struct cpu *c, int size)
{
	int op = c->reg & 7;
	u64 a = get_reg(c, X_RAX, size), v, d;
	bool rex = c->has_rex;

	if (op < 2) {
		v = get_rm(c, size, size == 8 ? 4 : size);
		alu(c, AND, v, imm(c, size), size);
		return;
	}
	v = get_rm(c, size, 0);
	switch (op) {
	case 2: set_rm(c, ~v, size, 0); return;
	case 3:
		d = alu(c, SUB, 0, v, size);
		set_rm(c, d, size, 0);
		return;
	case 4: case 5: {
		u128 r = op == 4 ? (u128)a * v : (u128)(sext(a, size) * sext(v, size));
		u64 low = (u64)r & mask(size), high = (u64)(r >> size * 8) & mask(size);
		if (size == 1) {
			c->s.gpr[X_RAX] = (c->s.gpr[X_RAX] & ~0xffffull) | low | high << 8;
		} else {
			set_reg(c, X_RAX, low, size);
			set_reg(c, X_RDX, high, size);
		}
		flag(c, CF | OF, op == 4 ? high != 0 : (u128)sext(low, size) != r);
		result_flags(c, low, size);
		return;
	}
	default: {
		c->has_rex = true;
		u64 high = size == 1 ? c->s.gpr[X_RAX] >> 8 & 0xff : get_reg(c, X_RDX, size), q, r;
		if (v == 0)
			fault(c, 0, false, 0);
		if (op == 6) {
			u128 n = (u128)high << size * 8 | a;
			if (n / v > mask(size))
				fault(c, 0, false, 0);
			q = (u64)(n / v), r = (u64)(n % v);
		} else {
			s128 n = size == 8 ? (s128)((u128)high << 64 | a) : (s128)(int64_t)sext((high << size * 8 | a) & mask(size * 2), size * 2), by = sext(v, size);
			if (by == -1 && n == (s128)((u128)1 << 127))
				fault(c, 0, false, 0);
			s128 whole = n / by;
			if (whole != sext((u64)whole & mask(size), size))
				fault(c, 0, false, 0);
			q = (u64)whole & mask(size), r = (u64)(n % by) & mask(size);
		}
		if (size == 1) {
			c->s.gpr[X_RAX] = (c->s.gpr[X_RAX] & ~0xffffull) | q | r << 8;
		} else {
			set_reg(c, X_RAX, q, size);
			set_reg(c, X_RDX, r, size);
		}
		c->has_rex = rex;
	}
	}
}

static void
group_ff(struct cpu *c, int size)
{
	int op = c->reg & 7, w = word(c);
	u64 v, at;
	u16 sel;

	switch (op) {
	case 0: case 1:
		v = get_rm(c, size, 0);
		set_rm(c, increment(c, v, op == 1, size), size, 0);
		return;
	case 2:
		if (size == 1)
			ud(c);
		v = get_rm(c, w, 0);
		push(c, c->s.rip, w);
		branch(c, v);
		return;
	case 4: if (size == 1) ud(c); branch(c, get_rm(c, w, 0)); return;
	case 6: if (size == 1) ud(c); push(c, get_rm(c, w, 0), w); return;
	case 3: case 5:
		if (!c->rm_mem || size == 1)
			ud(c);
		at = ea(c, 0);
		v = load(c, at, c->opsize);
		sel = (u16)load(c, at + (u64)c->opsize, 2);
		if (op == 3) {
			push(c, c->s.seg[X_CS].sel, c->opsize);
			push(c, c->s.rip, c->opsize);
		}
		load_cs(c, sel, c->s.cpl);
		c->s.rip = c->opsize == 2 ? (u16)v : v;
		return;
	default: ud(c);
	}
}

/* SSE moves, as programs use them on devices' memory. */
static bool
sse_move(struct cpu *c, u8 op)
{
	int size = 16;
	bool store_it = false;
	u64 v[2] = { 0 };

	switch (op) {
	case 0x10: case 0x11: size = c->rep == 0xf3 ? 4 : c->rep == 0xf2 ? 8 : 16; store_it = op & 1; break;
	case 0x28: case 0x29: store_it = op & 1; break;
	case 0x2b: case 0xe7: store_it = true; if (op == 0xe7 && !c->op16) return false; break;
	case 0x6f: case 0x7f: if (!c->op16 && c->rep != 0xf3) return false; store_it = op == 0x7f; break;
	case 0x6e: if (!c->op16) return false; size = c->rex & 8 ? 8 : 4; break;
	case 0x7e: if (c->rep == 0xf3) { size = 8; break; } if (!c->op16) return false; size = c->rex & 8 ? 8 : 4; store_it = true; break;
	case 0xd6: if (!c->op16) return false; size = 8; store_it = true; break;
	default: return false;
	}
	modrm(c);
	needs_fpu(c);
	if (c->rm_mem && size == 16 && (ea(c, 0) & 15) && op != 0x10 && op != 0x11 && c->rep != 0xf3)
		gp(c, 0);
	bool gpr = op == 0x6e || (op == 0x7e && c->rep != 0xf3);
	if (store_it) {
		memcpy(v, c->s.xmm[c->reg], (size_t)size);
		if (c->rm_mem)
			move(c, ea(c, 0), v, (u32)size, WRITE, c->s.cpl == 3);
		else if (gpr)
			set_reg(c, c->rm, v[0], size);
		else if (op == 0xd6)
			c->s.xmm[c->rm][0] = v[0], c->s.xmm[c->rm][1] = 0;
		else
			memcpy(c->s.xmm[c->rm], v, (size_t)size);
		return true;
	}
	if (c->rm_mem)
		move(c, ea(c, 0), v, (u32)size, READ, c->s.cpl == 3);
	else if (gpr)
		v[0] = get_reg(c, c->rm, size);
	else
		memcpy(v, c->s.xmm[c->rm], (size_t)size);
	memcpy(c->s.xmm[c->reg], v, c->rm_mem || gpr || op == 0x7e ? 16 : (size_t)size);
	return true;
}

static void
two_byte(struct cpu *c)
{
	struct x86_state *s = &c->s;
	u8 op = (u8)fetch(c, 1);
	int size = c->opsize, bytes = op & 1 ? size : 1;
	u32 out[4];
	u64 v, a;

	if (sse_move(c, op))
		return;
	switch (op) {
	case 0x00: group_00(c); break;
	case 0x01: group_01(c); break;
	case 0x02: case 0x03: {
		struct x86_seg g;
		if (!(s->cr0 & CR0_PE))
			ud(c);
		modrm(c);
		bool seen = visible(c, (u16)get_rm(c, 2, 0), op == 2 ? LAR : LSL, &g);
		if (seen)
			set_reg(c, c->reg, op == 2 ? (g.access & 0xff) << 8 | (g.access & 0xf000) << 8 : g.limit, size);
		flag(c, ZF, seen);
		break;
	}
	case 0x05:
		if (c->mode != 64 || !(s->efer & EFER_SCE))
			ud(c);
		s->gpr[X_RCX] = s->rip;
		s->gpr[11] = s->rflags & ~RF;
		s->rip = s->lstar;
		s->rflags &= ~(s->sfmask | RF);
		s->cpl = 0;
		s->seg[X_CS] = (struct x86_seg){ .sel = s->star >> 32 & 0xfffc, .limit = 0xffffffff, .access = 0xa09b };
		s->seg[X_SS] = (struct x86_seg){ .sel = (u16)((s->star >> 32 & 0xfffc) + 8), .limit = 0xffffffff, .access = 0xc093 };
		break;
	case 0x06: kernel_only(c); s->cr0 &= ~CR0_TS; break;
	case 0x08: case 0x09: kernel_only(c); break;
	case 0x0b: case 0x0e: case 0x0f: case 0xb9: case 0xff: ud(c);
	case 0x38:
		if (c->op16 && (fetch(c, 1) & 0xfc) == 0x80)	/* invept, invvpid, invpcid */
			ud(c);
		unknown(c);
	case 0x0d: case 0x18 ... 0x1f: modrm(c); break;
	case 0x20: case 0x22:
		modrm(c);
		c->rm = (u8)((c->rm & 7) | (c->rex & 1) << 3);
		kernel_only(c);
		if (op == 0x22) {
			set_cr(c, c->reg, get_reg(c, c->rm, c->mode == 64 ? 8 : 4));
		} else {
			v = c->reg == 0 ? s->cr0 : c->reg == 2 ? s->cr2 : c->reg == 3 ? s->cr3 : c->reg == 4 ? s->cr4 : s->cr8;
			set_reg(c, c->rm, v, c->mode == 64 ? 8 : 4);
		}
		break;
	case 0x21: modrm(c); kernel_only(c); set_reg(c, c->rm, c->reg == 6 ? 0xffff0ff0 : c->reg == 7 ? 0x400 : 0, c->mode == 64 ? 8 : 4); break;
	case 0x23: modrm(c); kernel_only(c); break;
	case 0x30: msr(c, true); break;
	case 0x32: msr(c, false); break;
	case 0x33:	/* rdpmc: no counters */
		if (s->cpl != 0 && !(s->cr4 & CR4_PCE))
			gp(c, 0);
		s->gpr[X_RAX] = s->gpr[X_RDX] = 0;
		break;
	case 0x31:
		v = c->env->tsc(c->env->arg);
		s->gpr[X_RAX] = (u32)v;
		s->gpr[X_RDX] = v >> 32;
		break;
	case 0x40 ... 0x4f:
		modrm(c);
		v = get_rm(c, size, 0);
		set_reg(c, c->reg, condition(c, op & 15) ? v : get_reg(c, c->reg, size), size);
		break;
	case 0x80 ... 0x8f:
		v = (u64)sext(fetch(c, c->mode == 64 || size != 2 ? 4 : 2), c->mode == 64 || size != 2 ? 4 : 2);
		if (condition(c, op & 15))
			branch(c, s->rip + v);
		break;
	case 0x90 ... 0x9f: modrm(c); set_rm(c, condition(c, op & 15), 1, 0); break;
	case 0xa0: case 0xa8: push(c, s->seg[op == 0xa0 ? X_FS : X_GS].sel, word(c)); break;
	case 0xa1: case 0xa9: load_seg(c, op == 0xa1 ? X_FS : X_GS, (u16)pop(c, word(c))); break;
	case 0xa2:
		c->env->cpuid(c->env->arg, (u32)s->gpr[X_RAX], (u32)s->gpr[X_RCX], out);
		s->gpr[X_RAX] = out[0], s->gpr[X_RBX] = out[1], s->gpr[X_RCX] = out[2], s->gpr[X_RDX] = out[3];
		break;
	case 0xa3: case 0xab: case 0xb3: case 0xbb: modrm(c); bit(c, op >> 3 & 3, get_reg(c, c->reg, size), 0); break;
	case 0xba:
		modrm(c);
		if ((c->reg & 7) < 4)
			ud(c);
		a = ea(c, 1);
		v = fetch(c, 1);
		c->ea = a;
		if (c->rm_mem)
			c->mod = 1;
		bit(c, c->reg & 3, v, 1);
		break;
	case 0xa4: case 0xac: modrm(c); a = c->rm_mem ? ea(c, 1) : 0; v = fetch(c, 1); if (c->rm_mem) c->ea = a, c->mod = 1; double_shift(c, op == 0xac, (u32)v, 0); break;
	case 0xa5: case 0xad: modrm(c); double_shift(c, op == 0xad, (u8)s->gpr[X_RCX], 0); break;
	case 0xae: group_ae(c); break;
	case 0xaf: {
		modrm(c);
		s128 r = sext(get_rm(c, size, 0), size) * sext(get_reg(c, c->reg, size), size);
		set_reg(c, c->reg, (u64)r, size);
		flag(c, CF | OF, sext((u64)r & mask(size), size) != r);
		break;
	}
	case 0xb0: case 0xb1:
		modrm(c);
		v = get_rm(c, bytes, 0);
		a = s->gpr[X_RAX] & mask(bytes);
		alu(c, CMP, a, v, bytes);
		if (a == v) {
			set_rm(c, get_reg(c, c->reg, bytes), bytes, 0);
		} else {
			bool rex = c->has_rex;
			if (c->rm_mem)
				set_rm(c, v, bytes, 0);
			c->has_rex = true;
			set_reg(c, X_RAX, v, bytes);
			c->has_rex = rex;
		}
		break;
	case 0xb2: case 0xb4: case 0xb5:
		modrm(c);
		if (!c->rm_mem)
			ud(c);
		v = load(c, ea(c, 0), size);
		load_seg(c, op == 0xb2 ? X_SS : op == 0xb4 ? X_FS : X_GS, (u16)load(c, ea(c, 0) + (u64)size, 2));
		set_reg(c, c->reg, v, size);
		break;
	case 0xb6: case 0xb7: modrm(c); set_reg(c, c->reg, get_rm(c, op & 1 ? 2 : 1, 0), size); break;
	case 0xbe: case 0xbf: modrm(c); set_reg(c, c->reg, (u64)sext(get_rm(c, op & 1 ? 2 : 1, 0), op & 1 ? 2 : 1), size); break;
	case 0xb8:
		if (c->rep != 0xf3)
			ud(c);
		modrm(c);
		v = get_rm(c, size, 0);
		s->rflags &= ~ARITH;
		flag(c, ZF, v == 0);
		set_reg(c, c->reg, (u64)__builtin_popcountll(v), size);
		break;
	case 0xbc: case 0xbd:
		if (c->rep == 0xf3)
			unknown(c);
		modrm(c);
		v = get_rm(c, size, 0);
		flag(c, ZF, v == 0);
		if (v != 0)
			set_reg(c, c->reg, (u64)(op == 0xbc ? __builtin_ctzll(v) : 63 - __builtin_clzll(v)), size);
		break;
	case 0xc0: case 0xc1:
		modrm(c);
		v = get_rm(c, bytes, 0);
		a = get_reg(c, c->reg, bytes);
		if (c->rm_mem) {
			set_rm(c, alu(c, ADD, v, a, bytes), bytes, 0);
			set_reg(c, c->reg, v, bytes);
		} else {
			a = alu(c, ADD, v, a, bytes);
			set_reg(c, c->reg, v, bytes);
			set_rm(c, a, bytes, 0);
		}
		break;
	case 0xc7: {
		modrm(c);
		if (!c->rm_mem || (c->reg & 7) != 1)
			ud(c);
		int half = c->rex & 8 ? 8 : 4;
		u64 m[2] = { 0 };
		if (half == 8 && (ea(c, 0) & 15))
			gp(c, 0);
		m[0] = load(c, ea(c, 0), half), m[1] = load(c, ea(c, 0) + (u64)half, half);
		bool same = m[0] == (s->gpr[X_RAX] & mask(half)) && m[1] == (s->gpr[X_RDX] & mask(half));
		flag(c, ZF, same);
		if (same) {
			store(c, ea(c, 0) + (u64)half, s->gpr[X_RCX], half);
			store(c, ea(c, 0), s->gpr[X_RBX], half);
		} else {
			s->gpr[X_RAX] = m[0], s->gpr[X_RDX] = m[1];
		}
		break;
	}
	case 0xc8 ... 0xcf: {
		int r = (op & 7) | (c->rex & 1) << 3;
		v = get_reg(c, r, size);
		set_reg(c, r, size == 8 ? __builtin_bswap64(v) : __builtin_bswap32((u32)v), size);
		break;
	}
	default: unknown(c);
	}
}

static void
x87(struct cpu *c, u8 op)
{
	modrm(c);
	needs_fpu(c);
	if (op == 0xdb && !c->rm_mem && c->reg == 4 && (c->rm & 7) == 3) {
		c->s.fcw = 0x37f, c->s.fsw = 0, c->s.fp_top = 0, c->s.fp_tags = 0;
		c->s.fip = c->s.fdp = 0, c->s.fop = 0;
	} else if (op == 0xdb && !c->rm_mem && c->reg == 4 && (c->rm & 7) == 2) {
		c->s.fsw &= 0x7f00;
	} else if (op == 0xd9 && c->rm_mem && (c->reg & 7) == 7) {
		store(c, ea(c, 0), c->s.fcw, 2);
	} else if (op == 0xd9 && c->rm_mem && (c->reg & 7) == 5) {
		c->s.fcw = (u16)load(c, ea(c, 0), 2);
	} else if (op == 0xdd && c->rm_mem && (c->reg & 7) == 7) {
		store(c, ea(c, 0), (u16)(c->s.fsw | c->s.fp_top << 11), 2);
	} else if (op == 0xdf && !c->rm_mem && c->reg == 4 && (c->rm & 7) == 0) {
		c->s.gpr[X_RAX] = (c->s.gpr[X_RAX] & ~0xffffull) | (u16)(c->s.fsw | c->s.fp_top << 11);
	} else if (op == 0xdb && !c->rm_mem && c->reg == 4 && ((c->rm & 7) < 2 || (c->rm & 7) == 4)) {
		/* fneni, fndisi and fnsetpm do nothing since the 387 */
	} else if (op == 0xdf && !c->rm_mem && c->reg == 0) {
		c->s.fp_tags &= (u8)~(1 << ((c->s.fp_top + c->rm) & 7));
		c->s.fp_tags &= (u8)~(1 << c->s.fp_top);
		c->s.fp_top = (c->s.fp_top + 1) & 7;
	} else if (op != 0xd9 || c->rm_mem || !x87_function(&c->s, (u8)(0xc0 | (c->reg & 7) << 3 | (c->rm & 7)))) {
		unknown(c);
	}
}

static enum x86_result
step(struct cpu *c)
{
	struct x86_state *s = &c->s;
	int size, bytes;
	u64 v, a;
	u8 op;

	c->seg_override = 0xff;
	for (;;) {
		op = (u8)fetch(c, 1);
		if (c->mode == 64 && (op & 0xf0) == 0x40) {
			c->rex = op, c->has_rex = true;
			op = (u8)fetch(c, 1);
			break;
		}
		if (op == 0x66) c->op16 = true;
		else if (op == 0x67) c->adsize = 0;
		else if (op == 0xf0) c->lock = true;
		else if (op == 0xf2 || op == 0xf3) c->rep = op;
		else if (op == 0x26 || op == 0x2e || op == 0x36 || op == 0x3e) c->seg_override = c->mode == 64 ? 0xff : (u8)(X_ES + (op >> 3 & 3));
		else if (op == 0x64 || op == 0x65) c->seg_override = op == 0x64 ? X_FS : X_GS;
		else break;
	}
	c->adsize = c->mode == 64 ? (c->adsize ? 8 : 4) : (c->mode == 32) == (c->adsize != 0) ? 4 : 2;
	c->opsize = c->mode == 64 ? (c->rex & 8 ? 8 : c->op16 ? 2 : 4) : (c->mode == 32) != c->op16 ? 4 : 2;
	size = c->opsize;
	bytes = op & 1 ? size : 1;
	c->s.irq_shadow = false;

	if (op < 0x40 && (op & 7) < 6) {
		int which = op >> 3;
		if ((op & 7) >= 4) {
			v = alu(c, which, get_reg(c, X_RAX, bytes), imm(c, bytes), bytes);
			if (which != CMP)
				set_reg(c, X_RAX, v, bytes);
			return X86_OK;
		}
		modrm(c);
		if (op & 2) {
			v = alu(c, which, get_reg(c, c->reg, bytes), get_rm(c, bytes, 0), bytes);
			if (which != CMP)
				set_reg(c, c->reg, v, bytes);
		} else {
			v = alu(c, which, get_rm(c, bytes, 0), get_reg(c, c->reg, bytes), bytes);
			if (which != CMP)
				set_rm(c, v, bytes, 0);
		}
		return X86_OK;
	}
	switch (op) {
	case 0x06: case 0x0e: case 0x16: case 0x1e:
		if (c->mode == 64)
			ud(c);
		push(c, s->seg[op >> 3].sel, size);
		break;
	case 0x07: case 0x17: case 0x1f:
		if (c->mode == 64)
			ud(c);
		load_seg(c, op >> 3, (u16)pop(c, size));
		s->irq_shadow = op == 0x17;
		break;
	case 0x0f: two_byte(c); break;
	case 0x62: case 0xd5:	/* AVX-512 and what comes after it */
		if (c->mode == 64)
			ud(c);
		unknown(c);
	case 0x40 ... 0x4f: set_reg(c, op & 7, increment(c, get_reg(c, op & 7, size), op & 8, size), size); break;
	case 0x50 ... 0x57: push(c, s->gpr[(op & 7) | (c->rex & 1) << 3], word(c)); break;
	case 0x58 ... 0x5f: v = pop(c, word(c)); set_reg(c, (op & 7) | (c->rex & 1) << 3, v, word(c)); break;
	case 0x60: {
		if (c->mode == 64)
			ud(c);
		u64 sp = s->gpr[X_RSP];
		for (int i = 0; i < 8; i++)
			push(c, i == X_RSP ? sp : s->gpr[i], size);
		break;
	}
	case 0x61:
		if (c->mode == 64)
			ud(c);
		for (int i = 7; i >= 0; i--) {
			v = pop(c, size);
			if (i != X_RSP)
				set_reg(c, i, v, size);
		}
		break;
	case 0x63:
		if (c->mode != 64)
			unknown(c);
		modrm(c);
		set_reg(c, c->reg, (u64)sext(get_rm(c, 4, 0), 4), size);
		break;
	case 0x68: push(c, imm(c, word(c)), word(c)); break;
	case 0x6a: push(c, (u64)sext(fetch(c, 1), 1), word(c)); break;
	case 0x69: case 0x6b: {
		int n = op == 0x6b ? 1 : size == 2 ? 2 : 4;
		modrm(c);
		s128 x = sext(get_rm(c, size, n), size), y = sext(fetch(c, n), n), r = x * y;
		set_reg(c, c->reg, (u64)r, size);
		flag(c, CF | OF, sext((u64)r & mask(size), size) != r);
		break;
	}
	case 0x6c ... 0x6f: case 0xa4 ... 0xa7: case 0xaa ... 0xaf:
		if (!string(c, op))
			s->rip = c->start;
		break;
	case 0x70 ... 0x7f:
		v = (u64)sext(fetch(c, 1), 1);
		if (condition(c, op & 15))
			branch(c, s->rip + v);
		break;
	case 0x80: case 0x81: case 0x82: case 0x83: {
		int n = op == 0x81 ? (size == 8 ? 4 : size) : 1;
		if (op == 0x82 && c->mode == 64)
			ud(c);
		modrm(c);
		int which = c->reg & 7;
		v = get_rm(c, bytes, n);
		u64 at = c->rm_mem ? ea(c, n) : 0;
		a = (u64)sext(fetch(c, n), n) & mask(bytes);
		v = alu(c, which, v, a, bytes);
		if (which != CMP) {
			if (c->rm_mem)
				store(c, at, v, bytes);
			else
				set_reg(c, c->rm, v, bytes);
		}
		break;
	}
	case 0x84: case 0x85: modrm(c); alu(c, AND, get_rm(c, bytes, 0), get_reg(c, c->reg, bytes), bytes); break;
	case 0x86: case 0x87:
		modrm(c);
		v = get_rm(c, bytes, 0);
		set_rm(c, get_reg(c, c->reg, bytes), bytes, 0);
		set_reg(c, c->reg, v, bytes);
		break;
	case 0x88: case 0x89: modrm(c); set_rm(c, get_reg(c, c->reg, bytes), bytes, 0); break;
	case 0x8a: case 0x8b: modrm(c); set_reg(c, c->reg, get_rm(c, bytes, 0), bytes); break;
	case 0x8c: modrm(c); if ((c->reg & 7) > 5) ud(c); set_rm(c, s->seg[c->reg & 7].sel, c->rm_mem ? 2 : size, 0); break;
	case 0x8d: modrm(c); if (!c->rm_mem) ud(c); v = c->mode == 64 && c->mod == 0 && c->rm == 5 ? s->rip + c->offset : c->offset; set_reg(c, c->reg, v & mask(c->adsize), size); break;
	case 0x8e:
		modrm(c);
		if ((c->reg & 7) > 5 || (c->reg & 7) == X_CS)
			ud(c);
		load_seg(c, c->reg & 7, (u16)get_rm(c, 2, 0));
		s->irq_shadow = (c->reg & 7) == X_SS;
		break;
	case 0x8f:
		v = pop(c, word(c));
		modrm(c);
		set_rm(c, v, word(c), 0);
		break;
	case 0x90 ... 0x97: {
		int r = (op & 7) | (c->rex & 1) << 3;
		if (r == 0)
			break;
		v = get_reg(c, r, size);
		set_reg(c, r, get_reg(c, X_RAX, size), size);
		set_reg(c, X_RAX, v, size);
		break;
	}
	case 0x98: set_reg(c, X_RAX, (u64)sext(s->gpr[X_RAX] & mask(size / 2), size / 2), size); break;
	case 0x99: set_reg(c, X_RDX, s->gpr[X_RAX] & top(size) ? ~0ull : 0, size); break;
	case 0x9a:
		if (c->mode == 64)
			ud(c);
		v = fetch(c, size);
		a = fetch(c, 2);
		push(c, s->seg[X_CS].sel, size);
		push(c, s->rip, size);
		load_cs(c, (u16)a, s->cpl);
		s->rip = v;
		break;
	case 0x9b: break;
	case 0x9c: push(c, s->rflags & ~(VM | RF), word(c)); break;
	case 0x9d: v = pop(c, word(c)); set_rflags(c, v, word(c), false); break;
	case 0x9e: s->rflags = (s->rflags & ~(SF | ZF | AF | PF | CF)) | (s->gpr[X_RAX] >> 8 & (SF | ZF | AF | PF | CF)); break;
	case 0x9f: s->gpr[X_RAX] = (s->gpr[X_RAX] & ~0xff00ull) | ((s->rflags & (SF | ZF | AF | PF | CF)) | 2) << 8; break;
	case 0xa0 ... 0xa3: {
		bool rex = c->has_rex;
		a = linear(c, c->seg_override != 0xff ? c->seg_override : X_DS, fetch(c, c->adsize));
		c->has_rex = true;
		if (op & 2)
			store(c, a, get_reg(c, X_RAX, bytes), bytes);
		else
			set_reg(c, X_RAX, load(c, a, bytes), bytes);
		c->has_rex = rex;
		break;
	}
	case 0xa8: case 0xa9: alu(c, AND, get_reg(c, X_RAX, bytes), imm(c, bytes), bytes); break;
	case 0xb0 ... 0xb7: v = fetch(c, 1); set_reg(c, (op & 7) | (c->rex & 1) << 3, v, 1); break;
	case 0xb8 ... 0xbf: v = fetch(c, size); set_reg(c, (op & 7) | (c->rex & 1) << 3, v, size); break;
	case 0xc0: case 0xc1: case 0xd0: case 0xd1: case 0xd2: case 0xd3: {
		int n = op < 0xd0;
		modrm(c);
		u64 at = c->rm_mem ? ea(c, n) : 0;
		v = c->rm_mem ? load(c, at, bytes) : get_reg(c, c->rm, bytes);
		a = n ? fetch(c, 1) : op < 0xd2 ? 1 : (u8)s->gpr[X_RCX];
		v = shift(c, c->reg & 7, v, (u32)a, bytes);
		if (c->rm_mem)
			store(c, at, v, bytes);
		else
			set_reg(c, c->rm, v, bytes);
		break;
	}
	case 0xc2: a = fetch(c, 2); v = pop(c, word(c)); move_sp(c, a); branch(c, v); break;
	case 0xc3: branch(c, pop(c, word(c))); break;
	case 0xc4: case 0xc5:
		if (c->mode == 64)
			unknown(c);
		modrm(c);
		if (!c->rm_mem)
			unknown(c);
		v = load(c, ea(c, 0), size);
		load_seg(c, op == 0xc4 ? X_ES : X_DS, (u16)load(c, ea(c, 0) + (u64)size, 2));
		set_reg(c, c->reg, v, size);
		break;
	case 0xc6: case 0xc7: {
		int n = bytes == 8 ? 4 : bytes;
		modrm(c);
		if ((c->reg & 7) != 0)
			ud(c);
		a = c->rm_mem ? ea(c, n) : 0;
		v = imm(c, bytes);
		if (c->rm_mem)
			store(c, a, v, bytes);
		else
			set_reg(c, c->rm, v, bytes);
		break;
	}
	case 0xc9:
		s->gpr[X_RSP] = (s->gpr[X_RSP] & ~mask(stack_size(c))) | (s->gpr[X_RBP] & mask(stack_size(c)));
		v = pop(c, word(c));
		set_reg(c, X_RBP, v, word(c));
		break;
	case 0xca: case 0xcb: {
		a = op == 0xca ? fetch(c, 2) : 0;
		v = pop(c, size);
		u16 sel = (u16)pop(c, size);
		if ((s->cr0 & CR0_PE) && (sel & 3) != s->cpl) {
			if ((sel & 3) < s->cpl)
				gp(c, sel & ~3u);
			move_sp(c, a);
			u64 sp = pop(c, size);
			u16 ss = (u16)pop(c, size);
			load_cs(c, sel, sel & 3);
			load_seg(c, X_SS, ss);
			s->gpr[X_RSP] = sp + a;
		} else {
			move_sp(c, a);
			load_cs(c, sel, s->cpl);
		}
		s->rip = v;
		break;
	}
	case 0xcc: enter_handler(c, 3, false, 0, true); break;
	case 0xcd: v = fetch(c, 1); enter_handler(c, (int)v, false, 0, true); break;
	case 0xcf: iret(c); break;
	case 0xd8 ... 0xdf: x87(c, op); break;
	case 0xe0: case 0xe1: case 0xe2: case 0xe3: {
		u64 to = (u64)sext(fetch(c, 1), 1), count = s->gpr[X_RCX] & mask(c->adsize);
		bool rex = c->has_rex, take;
		if (op == 0xe3) {
			take = count == 0;
		} else {
			count--;
			c->has_rex = true;
			set_reg(c, X_RCX, count, c->adsize);
			c->has_rex = rex;
			take = (count & mask(c->adsize)) != 0 && (op == 0xe2 || !(s->rflags & ZF) == (op == 0xe0));
		}
		if (take)
			branch(c, s->rip + to);
		break;
	}
	case 0xe4: case 0xe5: case 0xe6: case 0xe7: v = fetch(c, 1); in_out(c, (u16)v, op & 2, bytes == 8 ? 4 : bytes); break;
	case 0xec: case 0xed: case 0xee: case 0xef: in_out(c, (u16)s->gpr[X_RDX], op & 2, bytes == 8 ? 4 : bytes); break;
	case 0xe8: case 0xe9: {
		int n = c->mode == 64 || size != 2 ? 4 : 2;
		v = (u64)sext(fetch(c, n), n);
		if (op == 0xe8)
			push(c, s->rip, word(c));
		branch(c, s->rip + v);
		break;
	}
	case 0xeb: v = (u64)sext(fetch(c, 1), 1); branch(c, s->rip + v); break;
	case 0xea:
		if (c->mode == 64)
			ud(c);
		v = fetch(c, size);
		a = fetch(c, 2);
		load_cs(c, (u16)a, s->cpl);
		s->rip = v;
		break;
	case 0xf1: enter_handler(c, 1, false, 0, false); break;
	case 0xf4: kernel_only(c); return X86_HLT;
	case 0xf5: s->rflags ^= CF; break;
	case 0xf6: case 0xf7: modrm(c); group_f7(c, bytes); break;
	case 0xf8: flag(c, CF, false); break;
	case 0xf9: flag(c, CF, true); break;
	case 0xfa: case 0xfb:
		if ((s->cr0 & CR0_PE) && s->cpl > (s->rflags >> 12 & 3))
			gp(c, 0);
		s->irq_shadow = op == 0xfb && !(s->rflags & IF);
		flag(c, IF, op == 0xfb);
		break;
	case 0xfc: flag(c, DF, false); break;
	case 0xfd: flag(c, DF, true); break;
	case 0xfe: case 0xff: modrm(c); group_ff(c, bytes); break;
	default: unknown(c);
	}
	return X86_OK;
}

enum x86_result
x86_step(struct x86_state *s, const struct x86_env *env)
{
	struct cpu c = { .old = s, .s = *s, .env = env, .start = s->rip, .adsize = 1 };
	enum x86_result r;
	int how;

	c.mode = mode_of(s);
	if ((how = setjmp(c.out)) == 0) {
		r = step(&c);
		*s = c.s;
		return r;
	}
	if (how == GIVE_UP)
		return X86_UNKNOWN;
	return x86_deliver(s, env, c.vector, c.has_error, c.error, false);
}
