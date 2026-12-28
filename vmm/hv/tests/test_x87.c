/*
 * test_x87 [ROUNDS [SEED]]: arm64/x87.c against the Intel processor that this runs on. Results may differ in their last bit, which Intel leaves open;
 * everything else, flags and special values included, has to be the same.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../arm64/interp.h"
#include "../arm64/x87.h"

struct area {
	uint16_t fcw, fsw;
	uint8_t tags, none;
	uint16_t fop;
	uint64_t fip, fdp;
	uint32_t mxcsr, mask;
	struct { uint64_t m; uint16_t e, none[3]; } st[8];
	uint8_t rest[384];
} __attribute__((aligned(16)));

static uint64_t seed = 1;

static uint64_t
any(void)
{
	seed ^= seed << 13, seed ^= seed >> 7, seed ^= seed << 17;
	return seed * 0x2545f4914f6cdd1dull;
}

static unsigned pick(unsigned n) { return (unsigned)(any() >> 33) % n; }

static void
number(uint64_t *m, uint16_t *e, int around)
{
	unsigned kind = pick(12);

	*m = 1ull << 63 | any() >> (pick(3) == 0 ? pick(64) : 0);
	if (pick(6) == 0)
		*m = 1ull << 63;
	*e = (uint16_t)(pick(2) << 15 | (unsigned)(16383 + (kind < 8 ? around - (int)pick(8) + (around ? (int)pick(8) : 0) : (int)pick(200) - 100)));
	if (kind == 11) {
		*e = (uint16_t)(pick(2) << 15);
		switch (pick(6)) {
		case 0: *m = 0; break;
		case 1: *e |= 0x7fff, *m = 1ull << 63; break;
		case 2: *e |= 0x7fff, *m |= 1ull << 62; break;
		case 3: *e |= 0x7fff, *m = (*m & ~(1ull << 62)) | 1; break;
		case 4: *m >>= 1 + pick(60); break;
		case 5: *e |= 0x3fff, *m &= ~(1ull << 63); break;
		}
	}
}

int
main(int argc, char **argv)
{
	static const uint8_t ops[] = { 0xf0, 0xf1, 0xf2, 0xf3, 0xf9, 0xfb, 0xfe, 0xff };
	static struct area in, out, old;
	long rounds = argc > 1 ? atol(argv[1]) : 1000000, bad = 0, last_bit = 0;
	uint8_t code[8] __attribute__((aligned(16)));

	(void)code;
	seed = argc > 2 ? strtoull(argv[2], NULL, 0) : 1;
	__asm__ volatile("fxsave %0" : "=m"(old));
	for (long round = 0; round < rounds && bad < 20; round++) {
		int k = (int)pick(8);
		uint8_t op = ops[k];
		struct x86_state s = { 0 };
		unsigned top = pick(8), wrong = 0;

		in = old;
		in.fcw = (uint16_t)(0x33f | pick(4) << 10);
		in.fsw = (uint16_t)(top << 11 | (pick(4) == 0 ? 0x4700 & any() : 0));
		in.tags = 0;
		for (int i = 0; i < 8; i++) {
			number(&in.st[i].m, &in.st[i].e, op == 0xf0 ? -1 : op == 0xf9 ? -2 : op == 0xfb || op >= 0xfe || op == 0xf2 ? 8 : 0);
			if (i < 7 && (i > 1 || pick(100)))
				in.tags |= (uint8_t)(1 << ((top + (unsigned)i) & 7));
		}
		if (op == 0xf9 && (in.st[0].e & 0x7fff) != 0x7fff && ((in.st[0].e & 0x7fff) > 16381 || ((in.st[0].e & 0x7fff) == 16381 && in.st[0].m > 0x95f619980c4336f7)))
			continue;	/* outside of what it's for */
		if (op == 0xf0 && (in.st[0].e & 0x7fff) >= 16383 && (in.st[0].e & 0x7fff) != 0x7fff && (in.st[0].m << 1 || (in.st[0].e & 0x7fff) > 16383))
			continue;
#define NATIVE(n, b) case 0x##b: __asm__ volatile("fxrstor %1; .byte 0xd9, 0x" #b "; fxsave %0; fninit" : "=m"(out) : "m"(in)); break;
		switch (op) {
		NATIVE(0, f0) NATIVE(1, f1) NATIVE(2, f2) NATIVE(3, f3) NATIVE(4, f9) NATIVE(5, fb) NATIVE(6, fe) NATIVE(7, ff)
		}
		s.fcw = in.fcw, s.fsw = in.fsw & ~0x3800, s.fp_top = (uint8_t)top, s.fp_tags = in.tags;
		for (int i = 0; i < 8; i++)
			s.mm[(top + (unsigned)i) & 7] = in.st[i].m, s.fp_exp[(top + (unsigned)i) & 7] = in.st[i].e;
		x87_function(&s, op);
		bool near = false;
		for (int i = 0; i < 8; i++) {
			unsigned p = (s.fp_top + (unsigned)i) & 7;
			unsigned __int128 a = (unsigned __int128)(out.st[i].e & 0x7fff) << 63 | out.st[i].m << 1 >> 1, b = (unsigned __int128)(s.fp_exp[p] & 0x7fff) << 63 | s.mm[p] << 1 >> 1;
			if (!(out.tags >> p & 1))
				continue;
			if (out.st[i].e == s.fp_exp[p] && out.st[i].m == s.mm[p])
				continue;
			near = true;
			if ((out.st[i].e ^ s.fp_exp[p]) >> 15 || (a > b ? a - b : b - a) > 1 || (out.st[i].e & 0x7fff) == 0x7fff)
				wrong |= 1;
		}
		last_bit += near && !wrong;
		uint16_t fsw = (uint16_t)(s.fsw | s.fp_top << 11), look = near ? (uint16_t)~0x210 : (uint16_t)~0x200;
		if (out.tags != s.fp_tags)
			wrong |= 2;
		if ((fsw ^ out.fsw) & look)
			wrong |= 4;
		if (!wrong)
			continue;
		bad++;
		printf("round %ld, d9 %02x, wrong %#x: st0 %04x %016llx, st1 %04x %016llx, fcw %04x fsw %04x tags %02x\n", round, op, wrong, in.st[0].e, (long long)in.st[0].m, in.st[1].e,
		    (long long)in.st[1].m, in.fcw, in.fsw, in.tags);
		printf("  native %04x %016llx, %04x %016llx, fsw %04x tags %02x\n", out.st[0].e, (long long)out.st[0].m, out.st[1].e, (long long)out.st[1].m, out.fsw, out.tags);
		printf("  ours   %04x %016llx, %04x %016llx, fsw %04x tags %02x\n", s.fp_exp[s.fp_top], (long long)s.mm[s.fp_top], s.fp_exp[(s.fp_top + 1) & 7],
		    (long long)s.mm[(s.fp_top + 1) & 7], fsw, s.fp_tags);
	}
	printf("%ld functions: %ld wrong, %ld with another last bit\n", rounds, bad, last_bit);
	return (bad != 0);
}
