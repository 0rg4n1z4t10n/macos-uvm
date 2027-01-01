/*
 * The x87's sines, tangents, logarithms and powers, which neither ARM processors nor the engine have: x87_function does the instruction D9 F0..FF on
 * the registers of S. Numbers are worked out with 126 bits and rounded once, so the last bit is right but for the rarest cases; Intel's own parts
 * promise one unit in the last place. As in them, the sines go by a pi of 66 bits.
 */
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include "interp.h"
#include "x87.h"

typedef unsigned __int128 u128;
typedef uint64_t u64;

/* m * 2^(e - 127), m with its highest bit set, or 0 */
struct num {
	u128 m;
	int e;
	bool neg;
};

enum { IE = 1, DE = 2, ZE = 4, OE = 8, UE = 0x10, PE = 0x20, SF = 0x40, ES = 0x80, C0 = 0x100, C1 = 0x200, C2 = 0x400, C3 = 0x4000, BUSY = 0x8000 };
enum kind { ZERO, NORMAL, INFINITE, QUIET, SIGNALING, NONSENSE };

static struct num
normal(bool neg, int e, u128 m)
{
	int up = m >> 64 ? __builtin_clzll((u64)(m >> 64)) : m ? 64 + __builtin_clzll((u64)m) : 0;

	return ((struct num){ m << up, m ? e - up : 0, neg });
}

static struct num whole(int64_t v) { return (normal(v < 0, 127, v < 0 ? -(u128)v : (u128)v)); }
static struct num minus(struct num a) { a.neg = !a.neg; return (a); }
static struct num times2(struct num a, int n) { a.e += n; return (a); }

static struct num
add(struct num a, struct num b)
{
	if (a.m == 0 || (b.m != 0 && (b.e > a.e || (b.e == a.e && b.m > a.m)))) {
		struct num t = a;
		a = b, b = t;
	}
	if (b.m == 0 || a.e - b.e > 126)
		return (a);
	u128 low = b.m >> 1 >> (a.e - b.e), high = a.m >> 1;
	return (normal(a.neg, a.e + 1, a.neg == b.neg ? high + low : high - low));
}

static struct num
mul(struct num a, struct num b)
{
	u64 ah = (u64)(a.m >> 64), al = (u64)a.m, bh = (u64)(b.m >> 64), bl = (u64)b.m;
	u128 x = (u128)ah * bl, y = (u128)al * bh, low = (u128)(u64)x + (u64)y + (u64)((u128)al * bl >> 64);

	return (normal(a.neg != b.neg, a.e + b.e + 1, (u128)ah * bh + (x >> 64) + (y >> 64) + (low >> 64)));
}

static struct num
divide(struct num a, struct num b)
{
	u128 rest = a.m, q = 0;

	if (a.m == 0)
		return (a);
	for (int i = 0; i < 128; i++) {
		bool over = i > 0 && rest >> 127;
		if (i > 0)
			rest <<= 1;
		q <<= 1;
		if (over || rest >= b.m)
			rest -= b.m, q |= 1;
	}
	return (normal(a.neg != b.neg, a.e - b.e, q));
}

static struct num
atanh_small(struct num z, bool circle)	/* atanh z, or atan z: |z| at most 0.18 */
{
	struct num zz = mul(z, z), sum = { 0 };

	if (circle)
		zz = minus(zz);
	for (int k = 51; k > 0; k -= 2)
		sum = add(divide(whole(1), whole(k)), mul(sum, zz));
	return (mul(z, sum));
}

static struct num
ln2(void)
{
	return ((struct num){ (u128)0xb17217f7d1cf79ab << 64 | 0xc9e3b39803f2f6af, -1, false });
}

static struct num
power_less_1(struct num y)	/* |y| at most 0.7 */
{
	struct num sum = whole(1);

	for (int k = 34; k > 1; k--)
		sum = add(whole(1), divide(mul(sum, y), whole(k)));
	return (mul(y, sum));
}

static struct num
log2_of(struct num x)	/* x > 0 */
{
	int e = x.e;

	x.e = 0;
	if (x.m >> 64 > 0xb504f333f9de6484)
		x.e = -1, e++;
	return (add(whole(e), divide(times2(atanh_small(divide(add(x, whole(-1)), add(x, whole(1))), false), 1), ln2())));
}

static struct num
atan_of(struct num t)	/* 0 <= t <= 1 */
{
	struct num angle = { 0 };
	int k = t.m == 0 || t.e < -3 ? 0 : (int)(t.m >> (124 - t.e));

	for (int i = 1; i <= k; i++)	/* atan(i/8) = atan((i-1)/8) + atan(8 / (64 + i (i-1))) */
		angle = add(angle, atanh_small(divide(whole(8), whole(64 + i * (i - 1))), true));
	if (k != 0) {
		struct num c = times2(whole(k), -3);
		t = divide(add(t, minus(c)), add(whole(1), mul(t, c)));
	}
	return (add(angle, atanh_small(t, true)));
}

static struct num pi(void) { return ((struct num){ (u128)0xc90fdaa22168c234 << 64 | 0xc4c6628b80dc1cd1, 1, false }); }

/* x less a multiple of pi/2, and which quarter: with |x| < 2^63 and Intel's pi. */
static struct num
quarter(struct num x, unsigned *q)
{
	const u128 half_pi = (u128)0x3 << 64 | 0x243f6a8885a308d3;	/* 66 bits: pi/2 * 2^65 */
	u128 rest, m = x.m >> 64;	/* 64 bits: |x| = m * 2^(e - 63) */
	bool neg = x.neg;

	*q = 0;
	x.neg = false;
	if (x.e < -1)
		return (x.neg = neg, x);
	rest = m;	/* |x| = m * 2^(e + 2) / 2^65 */
	for (int i = 0; i < x.e + 2; i++) {
		rest <<= 1, *q <<= 1;
		if (rest >= half_pi)
			rest -= half_pi, *q |= 1;
	}
	if (rest > half_pi / 2) {
		*q += 1;
		x = normal(true, 127 - 65, half_pi - rest);
	} else {
		x = normal(false, 127 - 65, rest);
	}
	if (neg)
		*q = -*q, x.neg = !x.neg;
	return (x);
}

static void
sine_cosine(struct num x, struct num *sine, struct num *cosine)	/* |x| < 0.8 */
{
	struct num xx = minus(mul(x, x)), s = whole(1), c = whole(1);

	for (int k = 28; k > 0; k -= 2) {
		s = add(whole(1), divide(mul(s, xx), whole((int64_t)k * (k + 1))));
		c = add(whole(1), divide(mul(c, xx), whole((int64_t)k * (k - 1))));
	}
	*sine = mul(x, s), *cosine = c;
}

/* The registers */

struct fpu {
	struct x86_state *s;
	unsigned raised;
	bool up;	/* the last result was rounded away from zero */
};

static int slot(struct fpu *f, int i) { return ((f->s->fp_top + i) & 7); }

static enum kind
get(struct fpu *f, int i, struct num *n)
{
	int p = slot(f, i);
	u64 m = f->s->mm[p];
	int e = f->s->fp_exp[p] & 0x7fff;

	*n = normal(f->s->fp_exp[p] >> 15, (e ? e : 1) - 16383 + 64, m);
	if (e == 0x7fff)
		return (!(m >> 63) ? NONSENSE : m << 1 == 0 ? INFINITE : m >> 62 & 1 ? QUIET : SIGNALING);
	if (e != 0 && !(m >> 63))
		return (NONSENSE);
	if (e == 0 && m != 0)
		f->raised |= DE;
	return (m == 0 ? ZERO : NORMAL);
}

static void
put_raw(struct fpu *f, int i, uint16_t e, u64 m)
{
	int p = slot(f, i);

	f->s->fp_exp[p] = e, f->s->mm[p] = m, f->s->fp_tags |= (uint8_t)(1 << p);
}

static void put_nan(struct fpu *f, int i) { put_raw(f, i, 0xffff, 3ull << 62); }

static void
put(struct fpu *f, int i, struct num n)
{
	unsigned rc = f->s->fcw >> 10 & 3;
	int e = n.e + 16383;
	u64 m, dropped;
	bool up;

	if (n.m == 0) {
		put_raw(f, i, (uint16_t)(n.neg << 15), 0);
		return;
	}
	if (e <= 0) {
		f->raised |= UE;
		n.m = e < -126 ? 1 : n.m >> (1 - e) | 1;
		e = 0;
	}
	m = (u64)(n.m >> 64), dropped = (u64)n.m;
	up = rc == 0 ? dropped >> 63 && (dropped << 1 || m & 1) : rc == 3 ? false : dropped && (rc == 1) == n.neg;
	if (up && ++m == 0)
		m = 1ull << 63, e++;
	if (e == 0 && m >> 63)
		e = 1;
	f->raised |= PE;
	f->up = up;
	if (e >= 0x7fff) {
		f->raised |= OE;
		up = rc == 0 || (rc != 3 && (rc == 1) == n.neg);
		e = up ? 0x7fff : 0x7ffe, m = up ? 1ull << 63 : ~0ull;
	}
	put_raw(f, i, (uint16_t)(n.neg << 15 | e), m);
}

static void
pop(struct fpu *f)
{
	f->s->fp_tags &= (uint8_t)~(1 << f->s->fp_top);
	f->s->fp_top = (f->s->fp_top + 1) & 7;
}

/* A NaN for the result of one that comes in: the quiet one before the signaling one, else the one with the larger number, made quiet. */
static void
pass_nan(struct fpu *f, int to, int a, int b)
{
	int p = slot(f, a), q = slot(f, b);
	struct x86_state *s = f->s;
	bool an = (s->fp_exp[p] & 0x7fff) == 0x7fff && s->mm[p] << 1, bn = (s->fp_exp[q] & 0x7fff) == 0x7fff && s->mm[q] << 1;

	if (!an || (bn && ((s->mm[p] ^ s->mm[q]) >> 62 & 1 ? s->mm[q] >> 62 & 1 :
	    s->mm[q] != s->mm[p] ? s->mm[q] > s->mm[p] : s->fp_exp[p] >> 15)))
		p = q;
	put_raw(f, to, s->fp_exp[p], s->mm[p] | 1ull << 62);
}

static bool
nan_or_nonsense(struct fpu *f, int to, enum kind a, enum kind b, int ai, int bi)
{
	if (a == NONSENSE || b == NONSENSE) {
		f->raised |= IE;
		put_nan(f, to);
		return (true);
	}
	if (a < QUIET && b < QUIET)
		return (false);
	if (a == SIGNALING || b == SIGNALING)
		f->raised |= IE;
	f->raised &= ~DE;
	pass_nan(f, to, ai, bi);
	return (true);
}

/* ST1 * log2(ST0), or of 1 + ST0 */
static void
logarithm(struct fpu *f, bool plus1)
{
	struct num x, y, l;
	enum kind a = get(f, 0, &x), b = get(f, 1, &y);

	if (nan_or_nonsense(f, 1, a, b, 0, 1))
		return;
	if (plus1 && a == ZERO) {
		if (b == INFINITE)
			f->raised |= IE, put_nan(f, 1);
		else
			put_raw(f, 1, (uint16_t)((x.neg != y.neg) << 15), 0);
		return;
	}
	if (a == INFINITE && !(x.neg)) {
		if (b == ZERO)
			f->raised |= IE, put_nan(f, 1);
		else
			put_raw(f, 1, (uint16_t)(y.neg << 15 | 0x7fff), 1ull << 63);
		return;
	}
	if (a == ZERO) {
		if (b == ZERO)
			f->raised |= IE, put_nan(f, 1);
		else {
			if (b != INFINITE)
				f->raised |= ZE;
			put_raw(f, 1, (uint16_t)(!y.neg << 15 | 0x7fff), 1ull << 63);
		}
		return;
	}
	if (plus1 && a == NORMAL && x.e < -3) {
		l = divide(times2(atanh_small(divide(x, add(whole(2), x)), false), 1), ln2());
	} else {
		if (plus1)
			x = add(whole(1), x);
		if (a == INFINITE || x.neg || x.m == 0) {
			f->raised |= IE;
			put_nan(f, 1);
			return;
		}
		l = log2_of(x);
	}
	if (b == INFINITE) {
		if (l.m == 0)
			f->raised |= IE, put_nan(f, 1);
		else
			put_raw(f, 1, (uint16_t)((l.neg != y.neg) << 15 | 0x7fff), 1ull << 63);
	} else if (l.m == 0 || b == ZERO) {
		put_raw(f, 1, (uint16_t)(((l.m != 0 && l.neg) != y.neg) << 15), 0);
	} else {
		put(f, 1, mul(l, y));
	}
}

/* The angle of the point (ST0, ST1) */
static void
arctangent(struct fpu *f)
{
	struct num x, y, r;
	enum kind a = get(f, 0, &x), b = get(f, 1, &y);
	bool xneg = x.neg, yneg = y.neg;

	if (nan_or_nonsense(f, 1, a, b, 0, 1))
		return;
	x.neg = y.neg = false;
	if (a == INFINITE && b == INFINITE)
		r = times2(pi(), -2);
	else if (b == ZERO || a == INFINITE)
		r = (struct num){ 0 };
	else if (a == ZERO || b == INFINITE)
		r = times2(pi(), -1);
	else if (y.e > x.e || (y.e == x.e && y.m > x.m))
		r = add(times2(pi(), -1), minus(atan_of(divide(x, y))));
	else
		r = atan_of(divide(y, x));
	if (xneg)
		r = add(pi(), minus(r));
	r.neg = yneg;
	put(f, 1, r);
}

static bool
sines(struct fpu *f, uint8_t which)
{
	struct num x, s, c;
	enum kind a = get(f, 0, &x);
	unsigned q;

	if (a >= QUIET || a == INFINITE) {
		if (a == INFINITE)
			f->raised |= IE, put_nan(f, 0);
		else
			nan_or_nonsense(f, 0, a, ZERO, 0, 0);
		if (which == 0xf2 || which == 0xfb) {
			u64 m = f->s->mm[slot(f, 0)];
			uint16_t e = f->s->fp_exp[slot(f, 0)];
			f->s->fp_top = (f->s->fp_top - 1) & 7;
			put_raw(f, 0, e, m);
		}
		return (true);
	}
	if (a == NORMAL && x.e >= 63)
		return (false);
	if (a == ZERO) {
		s = x, c = whole(1);
	} else {
		x = quarter(x, &q);
		sine_cosine(x, &s, &c);
		if (q & 1) {
			struct num t = s;
			s = c, c = minus(t);
		}
		if (q & 2)
			s = minus(s), c = minus(c);
	}
	if (which == 0xff)
		s = c;
	if (which == 0xf2)
		s = a == ZERO ? x : divide(s, c);
	put(f, 0, s);
	if (a == ZERO)
		f->raised &= ~PE;
	if (which == 0xf2 || which == 0xfb) {
		f->s->fp_top = (f->s->fp_top - 1) & 7;
		if (which == 0xf2)
			put_raw(f, 0, 0x3fff, 1ull << 63);
		else if (a == ZERO)
			put_raw(f, 0, 0x3fff, 1ull << 63);
		else
			put(f, 0, c);
	}
	return (true);
}

static void
power(struct fpu *f)
{
	struct num x;
	enum kind a = get(f, 0, &x);

	if (nan_or_nonsense(f, 0, a, ZERO, 0, 0) || a == ZERO)
		return;
	if (a == INFINITE)
		put_raw(f, 0, x.neg ? 0xbfff : 0x7fff, 1ull << 63);
	else if (x.e < 0)
		put(f, 0, power_less_1(mul(x, ln2())));
	else if (x.e == 0 && x.m << 1 == 0)
		f->raised |= PE, put_raw(f, 0, x.neg ? 0xbffe : 0x3fff, 1ull << 63);
	/* beyond 1 the result is open: it stays */
}

bool
x87_function(struct x86_state *s, uint8_t which)
{
	struct fpu f = { .s = s };
	bool two = which == 0xf1 || which == 0xf3 || which == 0xf9, pushes = which == 0xf2 || which == 0xfb;
	struct x86_state before = *s;
	bool empty = !(s->fp_tags >> s->fp_top & 1) || (two && !(s->fp_tags >> ((s->fp_top + 1) & 7) & 1));
	bool full = pushes && s->fp_tags >> ((s->fp_top - 1) & 7) & 1, far = false;

	switch (which) {
	case 0xf0: case 0xf1: case 0xf2: case 0xf3: case 0xf9: case 0xfb: case 0xfe: case 0xff: break;
	default: return (false);
	}
	if (empty || full) {
		f.raised = IE | SF;
		put_nan(&f, two ? 1 : 0);
		if (pushes) {
			s->fp_top = (s->fp_top - 1) & 7;
			put_nan(&f, 0);
		}
	} else if (which == 0xf0) {
		power(&f);
	} else if (which == 0xf3) {
		arctangent(&f);
	} else if (two) {
		logarithm(&f, which == 0xf9);
	} else {
		far = !sines(&f, which);
	}
	if (f.raised & (IE | ZE))
		f.raised &= ~DE;
	if (two)
		pop(&f);
	if (f.raised & ~s->fcw & (IE | DE | ZE))	/* these faults leave the registers as they were */
		*s = before;
	s->fsw &= (uint16_t)~(C1 | (which == 0xf2 || which > 0xf9 ? C2 : 0));
	s->fsw |= (uint16_t)(f.raised & 0x7f) | ((f.raised & SF ? full : f.up) ? C1 : 0) | (far ? C2 : 0);
	if (s->fsw & ~s->fcw & 0x3f)
		s->fsw |= ES | BUSY;
	return (true);
}
