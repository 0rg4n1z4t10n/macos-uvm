/* swaptest.c: runs the two XNU files whose code depends on how the headers swap bytes, built both ways. */
#include <corecrypto/ccdigest.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define BOTH(name) apple_##name, ours_##name
typedef void finish(const struct ccdigest_info *, ccdigest_ctx_t, unsigned char *);
finish BOTH(ccdigest_final_64be);
typedef void multiply(const unsigned char *, const unsigned char *, unsigned char *);
multiply BOTH(ccmode_gcm_gf_mult_32), BOTH(ccmode_gcm_gf_mult_64);

void
cc_clear(size_t n, void *p)
{
	memset(p, 0, n);
}

void
cc_abort(const char *msg)
{
	puts(msg);
	abort();
}

static void
mix(ccdigest_state_t st, size_t nblocks, const void *in)
{
	const uint8_t *p = in;
	uint32_t *s = ccdigest_u32(st);

	for (size_t i = 0; i < nblocks * 64; i++) {
		s[i % 8] = (s[i % 8] ^ p[i]) * 0x01000193u + s[(i + 3) % 8];
	}
}

static void
fill(void *p, size_t n)
{
	for (uint8_t *b = p; n-- > 0; b++) {
		*b = (uint8_t)(rand() >> 7);
	}
}

int
main(void)
{
	static const struct ccdigest_info di = { .output_size = 32, .state_size = 32, .block_size = 64, .compress = mix };
	/* 1 in the bit order of NIST SP 800-38D. */
	static const uint8_t one[16] = { 0x80 };
	unsigned bad = 0, rounds = 200000;

	for (unsigned i = 0; i < rounds; i++) {
		uint8_t a[16], b[16], c[4][16], d[2][32];
		ccdigest_di_decl(&di, x);

		fill(a, sizeof(a));
		fill(b, sizeof(b));
		apple_ccmode_gcm_gf_mult_32(a, b, c[0]);
		ours_ccmode_gcm_gf_mult_32(a, b, c[1]);
		apple_ccmode_gcm_gf_mult_64(a, b, c[2]);
		ours_ccmode_gcm_gf_mult_64(a, b, c[3]);
		bad += memcmp(c[0], c[1], 16) || memcmp(c[0], c[2], 16) || memcmp(c[0], c[3], 16);
		ours_ccmode_gcm_gf_mult_64(a, one, c[0]);
		bad += memcmp(a, c[0], 16) != 0;

		fill(x, ccdigest_di_size(&di));
		ccdigest_num(&di, x) = i % 65;
		apple_ccdigest_final_64be(&di, x, d[0]);
		ours_ccdigest_final_64be(&di, x, d[1]);
		bad += memcmp(d[0], d[1], 32) != 0;
	}
	printf("byte order: %u rounds, %u differences\n", rounds, bad);
	return bad != 0;
}
