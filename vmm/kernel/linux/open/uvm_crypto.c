/* uvm_crypto.c: standalone implementation of the crypto function table XNU expects. */
#ifdef UVM_SELFTEST
#include "selftest_shim.h"
#else
#include <string.h>
#include <kern/debug.h>
#include <kern/startup.h>
#endif
#include <libkern/crypto/register_crypto.h>
#include "uvm_crypto.h"

#define UVM_MIN(a, b) ((a) < (b) ? (a) : (b))

static inline uint32_t
rol32(uint32_t x, unsigned n)
{
	return (x << n) | (x >> (32 - n));
}

static inline uint32_t
ror32(uint32_t x, unsigned n)
{
	return (x >> n) | (x << (32 - n));
}

static inline uint64_t
ror64(uint64_t x, unsigned n)
{
	return (x >> n) | (x << (64 - n));
}

static inline uint32_t
le32(const uint8_t *p)
{
	uint32_t v;
	memcpy(&v, p, sizeof(v));
	return v;
}

static inline void
put_le32(uint8_t *p, uint32_t v)
{
	memcpy(p, &v, sizeof(v));
}

static inline void
put_le64(uint8_t *p, uint64_t v)
{
	memcpy(p, &v, sizeof(v));
}

static inline uint32_t
be32(const uint8_t *p)
{
	return __builtin_bswap32(le32(p));
}

static inline void
put_be32(uint8_t *p, uint32_t v)
{
	put_le32(p, __builtin_bswap32(v));
}

static inline uint64_t
be64(const uint8_t *p)
{
	uint64_t v;
	memcpy(&v, p, sizeof(v));
	return __builtin_bswap64(v);
}

static inline void
put_be64(uint8_t *p, uint64_t v)
{
	put_le64(p, __builtin_bswap64(v));
}

void
uvm_wipe(void *p, size_t len)
{
	memset(p, 0, len);
	__asm__ volatile ("" : : "r"(p) : "memory");
}

static int
ct_differs(const void *a, const void *b, size_t len)
{
	const uint8_t *x = a, *y = b;
	uint8_t acc = 0;

	for (size_t i = 0; i < len; i++) {
		acc |= x[i] ^ y[i];
	}
	return acc != 0;
}

static void
xor_bytes(uint8_t *out, const uint8_t *a, const uint8_t *b, size_t len)
{
	for (size_t i = 0; i < len; i++) {
		out[i] = a[i] ^ b[i];
	}
}

#pragma mark Digests

static const uint64_t uvm_k512[80] = {
	0x428a2f98d728ae22ULL, 0x7137449123ef65cdULL, 0xb5c0fbcfec4d3b2fULL,
	0xe9b5dba58189dbbcULL, 0x3956c25bf348b538ULL, 0x59f111f1b605d019ULL,
	0x923f82a4af194f9bULL, 0xab1c5ed5da6d8118ULL, 0xd807aa98a3030242ULL,
	0x12835b0145706fbeULL, 0x243185be4ee4b28cULL, 0x550c7dc3d5ffb4e2ULL,
	0x72be5d74f27b896fULL, 0x80deb1fe3b1696b1ULL, 0x9bdc06a725c71235ULL,
	0xc19bf174cf692694ULL, 0xe49b69c19ef14ad2ULL, 0xefbe4786384f25e3ULL,
	0x0fc19dc68b8cd5b5ULL, 0x240ca1cc77ac9c65ULL, 0x2de92c6f592b0275ULL,
	0x4a7484aa6ea6e483ULL, 0x5cb0a9dcbd41fbd4ULL, 0x76f988da831153b5ULL,
	0x983e5152ee66dfabULL, 0xa831c66d2db43210ULL, 0xb00327c898fb213fULL,
	0xbf597fc7beef0ee4ULL, 0xc6e00bf33da88fc2ULL, 0xd5a79147930aa725ULL,
	0x06ca6351e003826fULL, 0x142929670a0e6e70ULL, 0x27b70a8546d22ffcULL,
	0x2e1b21385c26c926ULL, 0x4d2c6dfc5ac42aedULL, 0x53380d139d95b3dfULL,
	0x650a73548baf63deULL, 0x766a0abb3c77b2a8ULL, 0x81c2c92e47edaee6ULL,
	0x92722c851482353bULL, 0xa2bfe8a14cf10364ULL, 0xa81a664bbc423001ULL,
	0xc24b8b70d0f89791ULL, 0xc76c51a30654be30ULL, 0xd192e819d6ef5218ULL,
	0xd69906245565a910ULL, 0xf40e35855771202aULL, 0x106aa07032bbd1b8ULL,
	0x19a4c116b8d2d0c8ULL, 0x1e376c085141ab53ULL, 0x2748774cdf8eeb99ULL,
	0x34b0bcb5e19b48a8ULL, 0x391c0cb3c5c95a63ULL, 0x4ed8aa4ae3418acbULL,
	0x5b9cca4f7763e373ULL, 0x682e6ff3d6b2b8a3ULL, 0x748f82ee5defb2fcULL,
	0x78a5636f43172f60ULL, 0x84c87814a1f0ab72ULL, 0x8cc702081a6439ecULL,
	0x90befffa23631e28ULL, 0xa4506cebde82bde9ULL, 0xbef9a3f7b2c67915ULL,
	0xc67178f2e372532bULL, 0xca273eceea26619cULL, 0xd186b8c721c0c207ULL,
	0xeada7dd6cde0eb1eULL, 0xf57d4f7fee6ed178ULL, 0x06f067aa72176fbaULL,
	0x0a637dc5a2c898a6ULL, 0x113f9804bef90daeULL, 0x1b710b35131c471bULL,
	0x28db77f523047d84ULL, 0x32caab7b40c72493ULL, 0x3c9ebe0a15c9bebcULL,
	0x431d67c49c100d4cULL, 0x4cc5d4becb3e42b6ULL, 0x597f299cfc657e2aULL,
	0x5fcb6fab3ad6faecULL, 0x6c44198c4a475817ULL,
};

static const uint32_t uvm_iv256[8] = {
	0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
	0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
};

static const uint64_t uvm_iv384[8] = {
	0xcbbb9d5dc1059ed8ULL, 0x629a292a367cd507ULL, 0x9159015a3070dd17ULL,
	0x152fecd8f70e5939ULL, 0x67332667ffc00b31ULL, 0x8eb44a8768581511ULL,
	0xdb0c2e0d64f98fa7ULL, 0x47b5481dbefa4fa4ULL,
};

static const uint64_t uvm_iv512[8] = {
	0x6a09e667f3bcc908ULL, 0xbb67ae8584caa73bULL, 0x3c6ef372fe94f82bULL,
	0xa54ff53a5f1d36f1ULL, 0x510e527fade682d1ULL, 0x9b05688c2b3e6c1fULL,
	0x1f83d9abfb41bd6bULL, 0x5be0cd19137e2179ULL,
};

static const uint32_t uvm_md5_t[64] = {
	0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a,
	0xa8304613, 0xfd469501, 0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be,
	0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821, 0xf61e2562, 0xc040b340,
	0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
	0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8,
	0x676f02d9, 0x8d2a4c8a, 0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c,
	0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70, 0x289b7ec6, 0xeaa127fa,
	0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
	0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92,
	0xffeff47d, 0x85845dd1, 0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1,
	0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391,
};

static const uint32_t uvm_iv_md5[4] = {
	0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476,
};

static const uint32_t uvm_iv_sha1[5] = {
	0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0,
};

static void
md5_compress(ccdigest_state_t state, size_t nblocks, const void *data)
{
	static const uint8_t shifts[4][4] = {
		{ 7, 12, 17, 22 }, { 5, 9, 14, 20 }, { 4, 11, 16, 23 }, { 6, 10, 15, 21 },
	};
	uint32_t *h = ccdigest_u32(state);
	const uint8_t *in = data;

	for (; nblocks > 0; nblocks--, in += 64) {
		uint32_t a = h[0], b = h[1], c = h[2], d = h[3];

		for (unsigned i = 0; i < 64; i++) {
			uint32_t f, t;
			unsigned g;

			switch (i / 16) {
			case 0:
				f = (b & c) | (~b & d);
				g = i;
				break;
			case 1:
				f = (d & b) | (~d & c);
				g = (5 * i + 1) % 16;
				break;
			case 2:
				f = b ^ c ^ d;
				g = (3 * i + 5) % 16;
				break;
			default:
				f = c ^ (b | ~d);
				g = (7 * i) % 16;
				break;
			}
			t = d;
			d = c;
			c = b;
			b += rol32(a + f + uvm_md5_t[i] + le32(in + 4 * g), shifts[i / 16][i % 4]);
			a = t;
		}
		h[0] += a;
		h[1] += b;
		h[2] += c;
		h[3] += d;
	}
}

static void
sha1_compress(ccdigest_state_t state, size_t nblocks, const void *data)
{
	uint32_t *h = ccdigest_u32(state);
	const uint8_t *in = data;
	uint32_t w[80];

	for (; nblocks > 0; nblocks--, in += 64) {
		uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];

		for (unsigned i = 0; i < 16; i++) {
			w[i] = be32(in + 4 * i);
		}
		for (unsigned i = 16; i < 80; i++) {
			w[i] = rol32(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
		}
		for (unsigned i = 0; i < 80; i++) {
			uint32_t f, k, t;

			if (i < 20) {
				f = (b & c) | (~b & d);
				k = 0x5a827999;
			} else if (i < 40) {
				f = b ^ c ^ d;
				k = 0x6ed9eba1;
			} else if (i < 60) {
				f = (b & c) | (b & d) | (c & d);
				k = 0x8f1bbcdc;
			} else {
				f = b ^ c ^ d;
				k = 0xca62c1d6;
			}
			t = rol32(a, 5) + f + e + k + w[i];
			e = d;
			d = c;
			c = rol32(b, 30);
			b = a;
			a = t;
		}
		h[0] += a;
		h[1] += b;
		h[2] += c;
		h[3] += d;
		h[4] += e;
	}
}

static void
sha256_compress(ccdigest_state_t state, size_t nblocks, const void *data)
{
	uint32_t *h = ccdigest_u32(state);
	const uint8_t *in = data;
	uint32_t w[64], s[8];

	for (; nblocks > 0; nblocks--, in += 64) {
		for (unsigned i = 0; i < 16; i++) {
			w[i] = be32(in + 4 * i);
		}
		for (unsigned i = 16; i < 64; i++) {
			uint32_t s0 = ror32(w[i - 15], 7) ^ ror32(w[i - 15], 18) ^ (w[i - 15] >> 3);
			uint32_t s1 = ror32(w[i - 2], 17) ^ ror32(w[i - 2], 19) ^ (w[i - 2] >> 10);
			w[i] = w[i - 16] + s0 + w[i - 7] + s1;
		}
		memcpy(s, h, sizeof(s));
		for (unsigned i = 0; i < 64; i++) {
			uint32_t e1 = ror32(s[4], 6) ^ ror32(s[4], 11) ^ ror32(s[4], 25);
			uint32_t e0 = ror32(s[0], 2) ^ ror32(s[0], 13) ^ ror32(s[0], 22);
			uint32_t ch = (s[4] & s[5]) ^ (~s[4] & s[6]);
			uint32_t maj = (s[0] & s[1]) ^ (s[0] & s[2]) ^ (s[1] & s[2]);
			uint32_t t1 = s[7] + e1 + ch + (uint32_t)(uvm_k512[i] >> 32) + w[i];

			s[7] = s[6];
			s[6] = s[5];
			s[5] = s[4];
			s[4] = s[3] + t1;
			s[3] = s[2];
			s[2] = s[1];
			s[1] = s[0];
			s[0] = t1 + e0 + maj;
		}
		for (unsigned i = 0; i < 8; i++) {
			h[i] += s[i];
		}
	}
}

static void
sha512_compress(ccdigest_state_t state, size_t nblocks, const void *data)
{
	uint64_t *h = ccdigest_u64(state);
	const uint8_t *in = data;
	uint64_t w[80], s[8];

	for (; nblocks > 0; nblocks--, in += 128) {
		for (unsigned i = 0; i < 16; i++) {
			w[i] = be64(in + 8 * i);
		}
		for (unsigned i = 16; i < 80; i++) {
			uint64_t s0 = ror64(w[i - 15], 1) ^ ror64(w[i - 15], 8) ^ (w[i - 15] >> 7);
			uint64_t s1 = ror64(w[i - 2], 19) ^ ror64(w[i - 2], 61) ^ (w[i - 2] >> 6);
			w[i] = w[i - 16] + s0 + w[i - 7] + s1;
		}
		memcpy(s, h, sizeof(s));
		for (unsigned i = 0; i < 80; i++) {
			uint64_t e1 = ror64(s[4], 14) ^ ror64(s[4], 18) ^ ror64(s[4], 41);
			uint64_t e0 = ror64(s[0], 28) ^ ror64(s[0], 34) ^ ror64(s[0], 39);
			uint64_t ch = (s[4] & s[5]) ^ (~s[4] & s[6]);
			uint64_t maj = (s[0] & s[1]) ^ (s[0] & s[2]) ^ (s[1] & s[2]);
			uint64_t t1 = s[7] + e1 + ch + uvm_k512[i] + w[i];

			s[7] = s[6];
			s[6] = s[5];
			s[5] = s[4];
			s[4] = s[3] + t1;
			s[3] = s[2];
			s[2] = s[1];
			s[1] = s[0];
			s[0] = t1 + e0 + maj;
		}
		for (unsigned i = 0; i < 8; i++) {
			h[i] += s[i];
		}
	}
}

static uint64_t
digest_pad(const struct ccdigest_info *di, ccdigest_ctx_t ctx, uint8_t *state,
    uint8_t block[128], size_t length_field)
{
	unsigned num = ccdigest_num(di, ctx);
	uint64_t nbits = ccdigest_nbits(di, ctx) + (uint64_t)num * 8;

	memcpy(state, ccdigest_state(di, ctx), di->state_size);
	memcpy(block, ccdigest_data(di, ctx), num);
	block[num++] = 0x80;
	if (num > di->block_size - length_field) {
		memset(block + num, 0, di->block_size - num);
		di->compress((ccdigest_state_t)state, 1, block);
		num = 0;
	}
	memset(block + num, 0, di->block_size - num);
	return nbits;
}

/* The HMAC code passes an output buffer that lies inside ctx, so it is written last. */
static void
md5_final(const struct ccdigest_info *di, ccdigest_ctx_t ctx, unsigned char *digest)
{
	uint64_t state[2];
	uint8_t block[128];
	uint64_t nbits = digest_pad(di, ctx, (uint8_t *)state, block, 8);

	put_le64(block + 56, nbits);
	di->compress((ccdigest_state_t)state, 1, block);
	memcpy(digest, state, di->output_size);
	uvm_wipe(block, sizeof(block));
	uvm_wipe(state, sizeof(state));
}

static void
sha_final_32(const struct ccdigest_info *di, ccdigest_ctx_t ctx, unsigned char *digest)
{
	uint64_t state[4];
	uint8_t block[128];
	uint64_t nbits = digest_pad(di, ctx, (uint8_t *)state, block, 8);

	put_be64(block + 56, nbits);
	di->compress((ccdigest_state_t)state, 1, block);
	for (size_t i = 0; i < di->output_size / 4; i++) {
		put_be32(digest + 4 * i, ((uint32_t *)state)[i]);
	}
	uvm_wipe(block, sizeof(block));
	uvm_wipe(state, sizeof(state));
}

static void
sha_final_64(const struct ccdigest_info *di, ccdigest_ctx_t ctx, unsigned char *digest)
{
	uint64_t state[8];
	uint8_t block[128];
	uint64_t nbits = digest_pad(di, ctx, (uint8_t *)state, block, 16);

	put_be64(block + 120, nbits);
	di->compress((ccdigest_state_t)state, 1, block);
	for (size_t i = 0; i < di->output_size / 8; i++) {
		put_be64(digest + 8 * i, state[i]);
	}
	uvm_wipe(block, sizeof(block));
	uvm_wipe(state, sizeof(state));
}

static const struct ccdigest_info uvm_md5_di = {
	.output_size = 16,
	.state_size = 16,
	.block_size = 64,
	.oid_size = 10,
	.oid = CC_DIGEST_OID_MD5,
	.initial_state = uvm_iv_md5,
	.compress = md5_compress,
	.final = md5_final,
	.impl = CC_IMPL_UNKNOWN,
};

static const struct ccdigest_info uvm_sha1_di = {
	.output_size = 20,
	.state_size = 20,
	.block_size = 64,
	.oid_size = 7,
	.oid = CC_DIGEST_OID_SHA1,
	.initial_state = uvm_iv_sha1,
	.compress = sha1_compress,
	.final = sha_final_32,
	.impl = CC_IMPL_UNKNOWN,
};

static const struct ccdigest_info uvm_sha256_di = {
	.output_size = 32,
	.state_size = 32,
	.block_size = 64,
	.oid_size = 11,
	.oid = CC_DIGEST_OID_SHA256,
	.initial_state = uvm_iv256,
	.compress = sha256_compress,
	.final = sha_final_32,
	.impl = CC_IMPL_UNKNOWN,
};

static const struct ccdigest_info uvm_sha384_di = {
	.output_size = 48,
	.state_size = 64,
	.block_size = 128,
	.oid_size = 11,
	.oid = CC_DIGEST_OID_SHA384,
	.initial_state = uvm_iv384,
	.compress = sha512_compress,
	.final = sha_final_64,
	.impl = CC_IMPL_UNKNOWN,
};

static const struct ccdigest_info uvm_sha512_di = {
	.output_size = 64,
	.state_size = 64,
	.block_size = 128,
	.oid_size = 11,
	.oid = CC_DIGEST_OID_SHA512,
	.initial_state = uvm_iv512,
	.compress = sha512_compress,
	.final = sha_final_64,
	.impl = CC_IMPL_UNKNOWN,
};

static void
digest_init(const struct ccdigest_info *di, ccdigest_ctx_t ctx)
{
	memcpy(ccdigest_state(di, ctx), di->initial_state, di->state_size);
	memset(ccdigest_data(di, ctx), 0, di->block_size);
	ccdigest_nbits(di, ctx) = 0;
	ccdigest_num(di, ctx) = 0;
}

static void
digest_update(const struct ccdigest_info *di, ccdigest_ctx_t ctx,
    unsigned long len, const void *data)
{
	const uint8_t *in = data;
	unsigned num = ccdigest_num(di, ctx);

	if (num != 0) {
		size_t n = UVM_MIN(di->block_size - num, len);

		memcpy(ccdigest_data(di, ctx) + num, in, n);
		num += (unsigned)n;
		in += n;
		len -= n;
		if (num == di->block_size) {
			di->compress(ccdigest_state(di, ctx), 1, ccdigest_data(di, ctx));
			ccdigest_nbits(di, ctx) += (uint64_t)di->block_size * 8;
			num = 0;
		}
	}
	if (len >= di->block_size) {
		size_t nblocks = len / di->block_size;

		di->compress(ccdigest_state(di, ctx), nblocks, in);
		ccdigest_nbits(di, ctx) += (uint64_t)nblocks * di->block_size * 8;
		in += nblocks * di->block_size;
		len -= nblocks * di->block_size;
	}
	if (len != 0) {
		memcpy(ccdigest_data(di, ctx) + num, in, len);
		num += (unsigned)len;
	}
	ccdigest_num(di, ctx) = num;
}

static void
digest_final(const struct ccdigest_info *di, ccdigest_ctx_t ctx, void *digest)
{
	di->final(di, ctx, digest);
}

#define UVM_DIGEST_CTX_MAX ccdigest_ctx_size(64, 128)
#define UVM_HMAC_CTX_MAX   cchmac_ctx_size(64, 128)

static void
digest_oneshot(const struct ccdigest_info *di, unsigned long len,
    const void *data, void *digest)
{
	uint64_t storage[UVM_DIGEST_CTX_MAX / 8 + 1];
	ccdigest_ctx_t ctx = (ccdigest_ctx_t)storage;

	digest_init(di, ctx);
	digest_update(di, ctx, len, data);
	di->final(di, ctx, digest);
	uvm_wipe(storage, sizeof(storage));
}

void
uvm_sha256(const void *data, size_t len, uint8_t out[32])
{
	digest_oneshot(&uvm_sha256_di, len, data, out);
}

#pragma mark HMAC

static void
hmac_init(const struct ccdigest_info *di, cchmac_ctx_t ctx,
    unsigned long key_len, const void *key)
{
	uint8_t block[128];

	memset(block, 0, sizeof(block));
	if (key_len > di->block_size) {
		digest_oneshot(di, key_len, key, block);
	} else {
		memcpy(block, key, key_len);
	}
	for (size_t i = 0; i < di->block_size; i++) {
		block[i] ^= 0x5c;
	}
	memcpy(cchmac_ostate(di, ctx), di->initial_state, di->state_size);
	di->compress(cchmac_ostate(di, ctx), 1, block);

	for (size_t i = 0; i < di->block_size; i++) {
		block[i] ^= 0x5c ^ 0x36;
	}
	digest_init(di, cchmac_digest_ctx(di, ctx));
	digest_update(di, cchmac_digest_ctx(di, ctx), di->block_size, block);
	uvm_wipe(block, sizeof(block));
}

static void
hmac_update(const struct ccdigest_info *di, cchmac_ctx_t ctx,
    unsigned long data_len, const void *data)
{
	digest_update(di, cchmac_digest_ctx(di, ctx), data_len, data);
}

static void
hmac_final(const struct ccdigest_info *di, cchmac_ctx_t ctx, unsigned char *mac)
{
	uint8_t inner[MAX_DIGEST_OUTPUT_SIZE];
	ccdigest_ctx_t dctx = cchmac_digest_ctx(di, ctx);

	di->final(di, dctx, inner);
	memcpy(ccdigest_state(di, dctx), cchmac_ostate(di, ctx), di->state_size);
	ccdigest_nbits(di, dctx) = (uint64_t)di->block_size * 8;
	ccdigest_num(di, dctx) = 0;
	digest_update(di, dctx, di->output_size, inner);
	di->final(di, dctx, mac);
	uvm_wipe(inner, sizeof(inner));
}

static void
hmac_oneshot(const struct ccdigest_info *di, unsigned long key_len, const void *key,
    unsigned long data_len, const void *data, unsigned char *mac)
{
	uint64_t storage[UVM_HMAC_CTX_MAX / 8 + 2] CC_ALIGNED(16);
	cchmac_ctx_t ctx = (cchmac_ctx_t)storage;

	hmac_init(di, ctx, key_len, key);
	hmac_update(di, ctx, data_len, data);
	hmac_final(di, ctx, mac);
	uvm_wipe(storage, sizeof(storage));
}

#pragma mark AES

struct uvm_aes_key {
	uint32_t rk[60];
	uint32_t rounds;
};

static uint8_t aes_sbox[256];
static uint8_t aes_inv_sbox[256];
static uint32_t aes_te[256];
static uint32_t aes_td[256];

static inline uint8_t
xtime(uint8_t x)
{
	return (uint8_t)((x << 1) ^ ((x >> 7) * 0x1b));
}

static uint8_t
gf_mul(uint8_t a, uint8_t b)
{
	uint8_t r = 0;

	while (b != 0) {
		if (b & 1) {
			r ^= a;
		}
		a = xtime(a);
		b >>= 1;
	}
	return r;
}

static void
aes_build_tables(void)
{
	uint8_t p = 1, q = 1;

	/* p walks the powers of 3 while q walks the powers of its inverse 0xf6. */
	do {
		uint8_t s;

		p = p ^ xtime(p);
		q = gf_mul(q, 0xf6);
		s = q;
		for (unsigned i = 1; i <= 4; i++) {
			s ^= (uint8_t)((q << i) | (q >> (8 - i)));
		}
		aes_sbox[p] = s ^ 0x63;
	} while (p != 1);
	aes_sbox[0] = 0x63;

	for (unsigned i = 0; i < 256; i++) {
		aes_inv_sbox[aes_sbox[i]] = (uint8_t)i;
	}
	for (unsigned i = 0; i < 256; i++) {
		uint8_t s = aes_sbox[i], v = aes_inv_sbox[i];

		aes_te[i] = (uint32_t)xtime(s) | ((uint32_t)s << 8) |
		    ((uint32_t)s << 16) | ((uint32_t)(xtime(s) ^ s) << 24);
		aes_td[i] = (uint32_t)gf_mul(v, 14) | ((uint32_t)gf_mul(v, 9) << 8) |
		    ((uint32_t)gf_mul(v, 13) << 16) | ((uint32_t)gf_mul(v, 11) << 24);
	}
}

static uint32_t
aes_sub_word(uint32_t w)
{
	return (uint32_t)aes_sbox[w & 0xff] |
	       ((uint32_t)aes_sbox[(w >> 8) & 0xff] << 8) |
	       ((uint32_t)aes_sbox[(w >> 16) & 0xff] << 16) |
	       ((uint32_t)aes_sbox[w >> 24] << 24);
}

static int
aes_set_encrypt_key(struct uvm_aes_key *k, size_t key_len, const void *key)
{
	uint8_t rcon = 1;
	unsigned nk, total;

	if (key_len == 128 || key_len == 192 || key_len == 256) {
		key_len /= 8;
	}
	if (key_len != 16 && key_len != 24 && key_len != 32) {
		return CCERR_PARAMETER;
	}
	nk = (unsigned)key_len / 4;
	k->rounds = nk + 6;
	total = 4 * (k->rounds + 1);
	memcpy(k->rk, key, key_len);
	for (unsigned i = nk; i < total; i++) {
		uint32_t t = k->rk[i - 1];

		if (i % nk == 0) {
			t = aes_sub_word(ror32(t, 8)) ^ rcon;
			rcon = xtime(rcon);
		} else if (nk > 6 && i % nk == 4) {
			t = aes_sub_word(t);
		}
		k->rk[i] = k->rk[i - nk] ^ t;
	}
	return 0;
}

static int
aes_set_decrypt_key(struct uvm_aes_key *k, size_t key_len, const void *key)
{
	struct uvm_aes_key e;
	int rc = aes_set_encrypt_key(&e, key_len, key);

	if (rc != 0) {
		return rc;
	}
	k->rounds = e.rounds;
	for (unsigned r = 0; r <= e.rounds; r++) {
		for (unsigned c = 0; c < 4; c++) {
			uint32_t w = e.rk[4 * (e.rounds - r) + c];

			if (r != 0 && r != e.rounds) {
				w = aes_td[aes_sbox[w & 0xff]] ^
				    rol32(aes_td[aes_sbox[(w >> 8) & 0xff]], 8) ^
				    rol32(aes_td[aes_sbox[(w >> 16) & 0xff]], 16) ^
				    rol32(aes_td[aes_sbox[w >> 24]], 24);
			}
			k->rk[4 * r + c] = w;
		}
	}
	uvm_wipe(&e, sizeof(e));
	return 0;
}

static void
aes_encrypt_block(const struct uvm_aes_key *k, const uint8_t in[16], uint8_t out[16])
{
	const uint32_t *rk = k->rk;
	uint32_t s[4], t[4];

	for (unsigned c = 0; c < 4; c++) {
		s[c] = le32(in + 4 * c) ^ rk[c];
	}
	for (unsigned r = 1; r < k->rounds; r++) {
		for (unsigned c = 0; c < 4; c++) {
			t[c] = aes_te[s[c] & 0xff] ^
			    rol32(aes_te[(s[(c + 1) & 3] >> 8) & 0xff], 8) ^
			    rol32(aes_te[(s[(c + 2) & 3] >> 16) & 0xff], 16) ^
			    rol32(aes_te[s[(c + 3) & 3] >> 24], 24) ^ rk[4 * r + c];
		}
		memcpy(s, t, sizeof(s));
	}
	for (unsigned c = 0; c < 4; c++) {
		uint32_t w = (uint32_t)aes_sbox[s[c] & 0xff] |
		    ((uint32_t)aes_sbox[(s[(c + 1) & 3] >> 8) & 0xff] << 8) |
		    ((uint32_t)aes_sbox[(s[(c + 2) & 3] >> 16) & 0xff] << 16) |
		    ((uint32_t)aes_sbox[s[(c + 3) & 3] >> 24] << 24);
		put_le32(out + 4 * c, w ^ rk[4 * k->rounds + c]);
	}
}

static void
aes_decrypt_block(const struct uvm_aes_key *k, const uint8_t in[16], uint8_t out[16])
{
	const uint32_t *rk = k->rk;
	uint32_t s[4], t[4];

	for (unsigned c = 0; c < 4; c++) {
		s[c] = le32(in + 4 * c) ^ rk[c];
	}
	for (unsigned r = 1; r < k->rounds; r++) {
		for (unsigned c = 0; c < 4; c++) {
			t[c] = aes_td[s[c] & 0xff] ^
			    rol32(aes_td[(s[(c + 3) & 3] >> 8) & 0xff], 8) ^
			    rol32(aes_td[(s[(c + 2) & 3] >> 16) & 0xff], 16) ^
			    rol32(aes_td[s[(c + 1) & 3] >> 24], 24) ^ rk[4 * r + c];
		}
		memcpy(s, t, sizeof(s));
	}
	for (unsigned c = 0; c < 4; c++) {
		uint32_t w = (uint32_t)aes_inv_sbox[s[c] & 0xff] |
		    ((uint32_t)aes_inv_sbox[(s[(c + 3) & 3] >> 8) & 0xff] << 8) |
		    ((uint32_t)aes_inv_sbox[(s[(c + 2) & 3] >> 16) & 0xff] << 16) |
		    ((uint32_t)aes_inv_sbox[s[(c + 1) & 3] >> 24] << 24);
		put_le32(out + 4 * c, w ^ rk[4 * k->rounds + c]);
	}
}

static int
ecb_encrypt_init(__unused const struct ccmode_ecb *mode, ccecb_ctx *ctx,
    size_t key_len, const void *key)
{
	return aes_set_encrypt_key((struct uvm_aes_key *)ctx, key_len, key);
}

static int
ecb_decrypt_init(__unused const struct ccmode_ecb *mode, ccecb_ctx *ctx,
    size_t key_len, const void *key)
{
	return aes_set_decrypt_key((struct uvm_aes_key *)ctx, key_len, key);
}

static int
ecb_encrypt(const ccecb_ctx *ctx, size_t nblocks, const void *in, void *out)
{
	const uint8_t *src = in;
	uint8_t *dst = out;

	for (; nblocks > 0; nblocks--, src += 16, dst += 16) {
		aes_encrypt_block((const struct uvm_aes_key *)ctx, src, dst);
	}
	return 0;
}

static int
ecb_decrypt(const ccecb_ctx *ctx, size_t nblocks, const void *in, void *out)
{
	const uint8_t *src = in;
	uint8_t *dst = out;

	for (; nblocks > 0; nblocks--, src += 16, dst += 16) {
		aes_decrypt_block((const struct uvm_aes_key *)ctx, src, dst);
	}
	return 0;
}

static void
ecb_roundkey(const ccecb_ctx *ctx, unsigned r, void *key)
{
	const struct uvm_aes_key *k = (const struct uvm_aes_key *)ctx;

	if (r > k->rounds) {
		panic("uvm_crypto: AES round key %u out of range", r);
	}
	memcpy(key, &k->rk[4 * r], 16);
}

static const struct ccmode_ecb uvm_aes_ecb_encrypt = {
	.size = sizeof(struct uvm_aes_key),
	.block_size = 16,
	.init = ecb_encrypt_init,
	.ecb = ecb_encrypt,
	.roundkey = ecb_roundkey,
	.impl = CC_IMPL_UNKNOWN,
};

static const struct ccmode_ecb uvm_aes_ecb_decrypt = {
	.size = sizeof(struct uvm_aes_key),
	.block_size = 16,
	.init = ecb_decrypt_init,
	.ecb = ecb_decrypt,
	.roundkey = ecb_roundkey,
	.impl = CC_IMPL_UNKNOWN,
};

static int
cbc_encrypt_init(__unused const struct ccmode_cbc *mode, cccbc_ctx *ctx,
    size_t key_len, const void *key)
{
	return aes_set_encrypt_key((struct uvm_aes_key *)ctx, key_len, key);
}

static int
cbc_decrypt_init(__unused const struct ccmode_cbc *mode, cccbc_ctx *ctx,
    size_t key_len, const void *key)
{
	return aes_set_decrypt_key((struct uvm_aes_key *)ctx, key_len, key);
}

static int
cbc_encrypt(const cccbc_ctx *ctx, cccbc_iv *iv, size_t nblocks, const void *in, void *out)
{
	const uint8_t *src = in;
	uint8_t *dst = out, *chain = (uint8_t *)iv;

	for (; nblocks > 0; nblocks--, src += 16, dst += 16) {
		xor_bytes(chain, chain, src, 16);
		aes_encrypt_block((const struct uvm_aes_key *)ctx, chain, chain);
		memcpy(dst, chain, 16);
	}
	return 0;
}

static int
cbc_decrypt(const cccbc_ctx *ctx, cccbc_iv *iv, size_t nblocks, const void *in, void *out)
{
	const uint8_t *src = in;
	uint8_t *dst = out, *chain = (uint8_t *)iv;
	uint8_t saved[16];

	for (; nblocks > 0; nblocks--, src += 16, dst += 16) {
		memcpy(saved, src, 16);
		aes_decrypt_block((const struct uvm_aes_key *)ctx, src, dst);
		xor_bytes(dst, dst, chain, 16);
		memcpy(chain, saved, 16);
	}
	return 0;
}

static const struct ccmode_cbc uvm_aes_cbc_encrypt = {
	.size = sizeof(struct uvm_aes_key),
	.block_size = 16,
	.init = cbc_encrypt_init,
	.cbc = cbc_encrypt,
};

static const struct ccmode_cbc uvm_aes_cbc_decrypt = {
	.size = sizeof(struct uvm_aes_key),
	.block_size = 16,
	.init = cbc_decrypt_init,
	.cbc = cbc_decrypt,
};

struct uvm_ctr_ctx {
	struct uvm_aes_key key;
	uint8_t counter[16];
	uint8_t pad[16];
	uint32_t used;
};

static void
ctr_increment(uint8_t *counter, size_t len)
{
	while (len > 0 && ++counter[--len] == 0) {
	}
}

static int
ctr_setctr(__unused const struct ccmode_ctr *mode, ccctr_ctx *ctx, const void *ctr)
{
	struct uvm_ctr_ctx *c = (struct uvm_ctr_ctx *)ctx;

	memcpy(c->counter, ctr, 16);
	c->used = 16;
	return 0;
}

static int
ctr_init(const struct ccmode_ctr *mode, ccctr_ctx *ctx, size_t key_len,
    const void *key, const void *iv)
{
	struct uvm_ctr_ctx *c = (struct uvm_ctr_ctx *)ctx;
	int rc = aes_set_encrypt_key(&c->key, key_len, key);

	return rc != 0 ? rc : ctr_setctr(mode, ctx, iv);
}

static int
ctr_crypt(ccctr_ctx *ctx, size_t nbytes, const void *in, void *out)
{
	struct uvm_ctr_ctx *c = (struct uvm_ctr_ctx *)ctx;
	const uint8_t *src = in;
	uint8_t *dst = out;

	while (nbytes > 0) {
		size_t n;

		if (c->used == 16) {
			aes_encrypt_block(&c->key, c->counter, c->pad);
			ctr_increment(c->counter, 16);
			c->used = 0;
		}
		n = UVM_MIN(nbytes, (size_t)(16 - c->used));
		xor_bytes(dst, src, c->pad + c->used, n);
		c->used += (uint32_t)n;
		src += n;
		dst += n;
		nbytes -= n;
	}
	return 0;
}

static const struct ccmode_ctr uvm_aes_ctr = {
	.size = sizeof(struct uvm_ctr_ctx),
	.block_size = 1,
	.ecb_block_size = 16,
	.init = ctr_init,
	.setctr = ctr_setctr,
	.ctr = ctr_crypt,
};

struct uvm_xts_ctx {
	struct uvm_aes_key data;
	struct uvm_aes_key tweak;
};

static int
xts_encrypt_init(__unused const struct ccmode_xts *mode, ccxts_ctx *ctx,
    size_t key_len, const void *data_key, const void *tweak_key)
{
	struct uvm_xts_ctx *x = (struct uvm_xts_ctx *)ctx;
	int rc = aes_set_encrypt_key(&x->data, key_len, data_key);

	return rc != 0 ? rc : aes_set_encrypt_key(&x->tweak, key_len, tweak_key);
}

static int
xts_decrypt_init(__unused const struct ccmode_xts *mode, ccxts_ctx *ctx,
    size_t key_len, const void *data_key, const void *tweak_key)
{
	struct uvm_xts_ctx *x = (struct uvm_xts_ctx *)ctx;
	int rc = aes_set_decrypt_key(&x->data, key_len, data_key);

	return rc != 0 ? rc : aes_set_encrypt_key(&x->tweak, key_len, tweak_key);
}

static void
xts_encrypt_key_sched(const struct ccmode_xts *mode, ccxts_ctx *ctx,
    size_t key_len, const void *data_key, const void *tweak_key)
{
	if (xts_encrypt_init(mode, ctx, key_len, data_key, tweak_key) != 0) {
		panic("uvm_crypto: bad XTS key length %zu", key_len);
	}
}

static void
xts_decrypt_key_sched(const struct ccmode_xts *mode, ccxts_ctx *ctx,
    size_t key_len, const void *data_key, const void *tweak_key)
{
	if (xts_decrypt_init(mode, ctx, key_len, data_key, tweak_key) != 0) {
		panic("uvm_crypto: bad XTS key length %zu", key_len);
	}
}

static int
xts_set_tweak(const ccxts_ctx *ctx, ccxts_tweak *tweak, const void *iv)
{
	aes_encrypt_block(&((const struct uvm_xts_ctx *)ctx)->tweak, iv, (uint8_t *)tweak);
	return 0;
}

static void
xts_next_tweak(uint8_t t[16])
{
	uint64_t lo, hi, carry;

	memcpy(&lo, t, 8);
	memcpy(&hi, t + 8, 8);
	carry = hi >> 63;
	hi = (hi << 1) | (lo >> 63);
	lo = (lo << 1) ^ (carry * 0x87);
	memcpy(t, &lo, 8);
	memcpy(t + 8, &hi, 8);
}

static void *
xts_encrypt_blocks(const ccxts_ctx *ctx, ccxts_tweak *tweak, size_t nblocks,
    const void *in, void *out)
{
	const struct uvm_xts_ctx *x = (const struct uvm_xts_ctx *)ctx;
	const uint8_t *src = in;
	uint8_t *dst = out, *t = (uint8_t *)tweak;
	uint8_t buf[16];

	for (; nblocks > 0; nblocks--, src += 16, dst += 16) {
		xor_bytes(buf, src, t, 16);
		aes_encrypt_block(&x->data, buf, buf);
		xor_bytes(dst, buf, t, 16);
		xts_next_tweak(t);
	}
	return tweak;
}

static void *
xts_decrypt_blocks(const ccxts_ctx *ctx, ccxts_tweak *tweak, size_t nblocks,
    const void *in, void *out)
{
	const struct uvm_xts_ctx *x = (const struct uvm_xts_ctx *)ctx;
	const uint8_t *src = in;
	uint8_t *dst = out, *t = (uint8_t *)tweak;
	uint8_t buf[16];

	for (; nblocks > 0; nblocks--, src += 16, dst += 16) {
		xor_bytes(buf, src, t, 16);
		aes_decrypt_block(&x->data, buf, buf);
		xor_bytes(dst, buf, t, 16);
		xts_next_tweak(t);
	}
	return tweak;
}

static const struct ccmode_xts uvm_aes_xts_encrypt = {
	.size = sizeof(struct uvm_xts_ctx),
	.tweak_size = 16,
	.block_size = 16,
	.init = xts_encrypt_init,
	.key_sched = xts_encrypt_key_sched,
	.set_tweak = xts_set_tweak,
	.xts = xts_encrypt_blocks,
	.impl = CC_IMPL_UNKNOWN,
};

static const struct ccmode_xts uvm_aes_xts_decrypt = {
	.size = sizeof(struct uvm_xts_ctx),
	.tweak_size = 16,
	.block_size = 16,
	.init = xts_decrypt_init,
	.key_sched = xts_decrypt_key_sched,
	.set_tweak = xts_set_tweak,
	.xts = xts_decrypt_blocks,
	.impl = CC_IMPL_UNKNOWN,
};

#pragma mark GCM

enum { GCM_NEED_IV = 1, GCM_AAD, GCM_TEXT, GCM_DONE };

struct uvm_gcm_ctx {
	struct uvm_aes_key key;
	uint32_t state;
	uint64_t table[16][2];
	uint8_t hash[16];
	uint8_t iv[12];
	uint8_t managed_iv;
	uint8_t decrypt;
	uint8_t tag_mask[16];
	uint8_t counter[16];
	uint8_t pad[16];
	uint64_t aad_len;
	uint64_t text_len;
};

static void
ghash_init(struct uvm_gcm_ctx *g)
{
	uint8_t h[16] = { 0 };
	uint64_t hi, lo;

	aes_encrypt_block(&g->key, h, h);
	hi = be64(h);
	lo = be64(h + 8);

	/* table[n] is n * H, with the four bits of n in GCM's reflected order. */
	g->table[0][0] = g->table[0][1] = 0;
	for (unsigned i = 8; i > 0; i >>= 1) {
		uint64_t carry = lo & 1;

		g->table[i][0] = hi;
		g->table[i][1] = lo;
		lo = (lo >> 1) | (hi << 63);
		hi = (hi >> 1) ^ (carry * 0xe100000000000000ULL);
	}
	for (unsigned i = 2; i < 16; i <<= 1) {
		for (unsigned j = 1; j < i; j++) {
			g->table[i + j][0] = g->table[i][0] ^ g->table[j][0];
			g->table[i + j][1] = g->table[i][1] ^ g->table[j][1];
		}
	}
	uvm_wipe(h, sizeof(h));
}

static void
ghash_mul(const struct uvm_gcm_ctx *g, uint8_t x[16])
{
	uint64_t hi = 0, lo = 0;

	for (int i = 31; i >= 0; i--) {
		unsigned nibble = (i & 1) ? (x[i / 2] & 0xf) : (x[i / 2] >> 4);

		if (i != 31) {
			unsigned rem = lo & 0xf;

			lo = (lo >> 4) | (hi << 60);
			hi >>= 4;
			for (unsigned b = 0; b < 4; b++) {
				if (rem & (1u << b)) {
					hi ^= 0xe100000000000000ULL >> (3 - b);
				}
			}
		}
		hi ^= g->table[nibble][0];
		lo ^= g->table[nibble][1];
	}
	put_be64(x, hi);
	put_be64(x + 8, lo);
}

static void
ghash_bytes(struct uvm_gcm_ctx *g, uint64_t *total, const uint8_t *in, size_t len)
{
	size_t pos = *total & 15;

	*total += len;
	while (len > 0) {
		size_t n = UVM_MIN(len, 16 - pos);

		xor_bytes(g->hash + pos, g->hash + pos, in, n);
		in += n;
		len -= n;
		pos += n;
		if (pos == 16) {
			ghash_mul(g, g->hash);
			pos = 0;
		}
	}
}

static void
ghash_pad(struct uvm_gcm_ctx *g, uint64_t total)
{
	if (total & 15) {
		ghash_mul(g, g->hash);
	}
}

static void
ghash_lengths(struct uvm_gcm_ctx *g, uint64_t a, uint64_t b)
{
	uint8_t block[16];

	put_be64(block, a * 8);
	put_be64(block + 8, b * 8);
	xor_bytes(g->hash, g->hash, block, 16);
	ghash_mul(g, g->hash);
}

static int
gcm_reset(ccgcm_ctx *ctx)
{
	struct uvm_gcm_ctx *g = (struct uvm_gcm_ctx *)ctx;

	memset(g->hash, 0, sizeof(g->hash));
	g->aad_len = 0;
	g->text_len = 0;
	g->state = GCM_NEED_IV;
	return 0;
}

static int
gcm_init(const struct ccmode_gcm *mode, ccgcm_ctx *ctx, size_t key_len, const void *key)
{
	struct uvm_gcm_ctx *g = (struct uvm_gcm_ctx *)ctx;
	int rc;

	memset(g, 0, sizeof(*g));
	rc = aes_set_encrypt_key(&g->key, key_len, key);
	if (rc != 0) {
		return rc;
	}
	g->decrypt = mode->encdec == CCMODE_GCM_DECRYPTOR;
	ghash_init(g);
	return gcm_reset(ctx);
}

static void
gcm_start(struct uvm_gcm_ctx *g)
{
	aes_encrypt_block(&g->key, g->counter, g->tag_mask);
	ctr_increment(g->counter + 12, 4);
	memset(g->hash, 0, sizeof(g->hash));
	g->state = GCM_AAD;
}

static int
gcm_set_iv(ccgcm_ctx *ctx, size_t iv_len, const void *iv)
{
	struct uvm_gcm_ctx *g = (struct uvm_gcm_ctx *)ctx;

	if (g->state != GCM_NEED_IV || g->managed_iv) {
		return CCMODE_INVALID_CALL_SEQUENCE;
	}
	if (iv_len == 0) {
		return CCMODE_INVALID_INPUT;
	}
	if (iv_len == 12) {
		memcpy(g->counter, iv, 12);
		put_be32(g->counter + 12, 1);
	} else {
		uint64_t total = 0;

		ghash_bytes(g, &total, iv, iv_len);
		ghash_pad(g, total);
		ghash_lengths(g, 0, total);
		memcpy(g->counter, g->hash, 16);
	}
	gcm_start(g);
	return 0;
}

static int
gcm_init_with_iv(const struct ccmode_gcm *mode, ccgcm_ctx *ctx, size_t key_len,
    const void *key, const void *iv)
{
	struct uvm_gcm_ctx *g = (struct uvm_gcm_ctx *)ctx;
	int rc = gcm_init(mode, ctx, key_len, key);

	if (rc == 0) {
		rc = gcm_set_iv(ctx, 12, iv);
	}
	if (rc == 0) {
		memcpy(g->iv, iv, 12);
		g->managed_iv = 1;
	}
	return rc;
}

static int
gcm_inc_iv(__unused const struct ccmode_gcm *mode, ccgcm_ctx *ctx, void *iv)
{
	struct uvm_gcm_ctx *g = (struct uvm_gcm_ctx *)ctx;

	if (g->state != GCM_NEED_IV || !g->managed_iv) {
		return CCMODE_INVALID_CALL_SEQUENCE;
	}
	ctr_increment(g->iv + 4, 8);
	memcpy(iv, g->iv, 12);
	memcpy(g->counter, g->iv, 12);
	put_be32(g->counter + 12, 1);
	gcm_start(g);
	return 0;
}

static int
gcm_aad(ccgcm_ctx *ctx, size_t nbytes, const void *in)
{
	struct uvm_gcm_ctx *g = (struct uvm_gcm_ctx *)ctx;

	if (g->state != GCM_AAD) {
		return CCMODE_INVALID_CALL_SEQUENCE;
	}
	ghash_bytes(g, &g->aad_len, in, nbytes);
	return 0;
}

static int
gcm_crypt(ccgcm_ctx *ctx, size_t nbytes, const void *in, void *out)
{
	struct uvm_gcm_ctx *g = (struct uvm_gcm_ctx *)ctx;
	const uint8_t *src = in;
	uint8_t *dst = out;

	if (g->state == GCM_AAD) {
		ghash_pad(g, g->aad_len);
		g->state = GCM_TEXT;
	}
	if (g->state != GCM_TEXT) {
		return CCMODE_INVALID_CALL_SEQUENCE;
	}
	if (nbytes > CCGCM_TEXT_MAX_NBYTES - g->text_len) {
		return CCMODE_INVALID_INPUT;
	}
	while (nbytes > 0) {
		size_t pos = g->text_len & 15;
		size_t n = UVM_MIN(nbytes, 16 - pos);

		if (pos == 0) {
			aes_encrypt_block(&g->key, g->counter, g->pad);
			ctr_increment(g->counter + 12, 4);
		}
		if (g->decrypt) {
			ghash_bytes(g, &g->text_len, src, n);
			xor_bytes(dst, src, g->pad + pos, n);
		} else {
			xor_bytes(dst, src, g->pad + pos, n);
			ghash_bytes(g, &g->text_len, dst, n);
		}
		src += n;
		dst += n;
		nbytes -= n;
	}
	return 0;
}

static int
gcm_finalize(ccgcm_ctx *ctx, size_t tag_len, void *tag)
{
	struct uvm_gcm_ctx *g = (struct uvm_gcm_ctx *)ctx;
	uint8_t computed[16];
	int rc = 0;

	if (g->state == GCM_AAD) {
		ghash_pad(g, g->aad_len);
	} else if (g->state == GCM_TEXT) {
		ghash_pad(g, g->text_len);
	} else {
		return CCMODE_INVALID_CALL_SEQUENCE;
	}
	if (tag_len > 16) {
		tag_len = 16;
	}
	ghash_lengths(g, g->aad_len, g->text_len);
	xor_bytes(computed, g->hash, g->tag_mask, 16);
	if (g->decrypt && (tag_len == 0 || ct_differs(computed, tag, tag_len))) {
		rc = CCMODE_INTEGRITY_FAILURE;
	}
	memcpy(tag, computed, tag_len);
	g->state = GCM_DONE;
	return rc;
}

static const struct ccmode_gcm uvm_aes_gcm_encrypt = {
	.size = sizeof(struct uvm_gcm_ctx),
	.encdec = CCMODE_GCM_ENCRYPTOR,
	.block_size = 1,
	.init = gcm_init,
	.set_iv = gcm_set_iv,
	.gmac = gcm_aad,
	.gcm = gcm_crypt,
	.finalize = gcm_finalize,
	.reset = gcm_reset,
};

static const struct ccmode_gcm uvm_aes_gcm_decrypt = {
	.size = sizeof(struct uvm_gcm_ctx),
	.encdec = CCMODE_GCM_DECRYPTOR,
	.block_size = 1,
	.init = gcm_init,
	.set_iv = gcm_set_iv,
	.gmac = gcm_aad,
	.gcm = gcm_crypt,
	.finalize = gcm_finalize,
	.reset = gcm_reset,
};

#pragma mark CBC with ciphertext stealing (CS3)

static size_t
cts3_encrypt(const struct ccmode_cbc *cbc, cccbc_ctx *key, cccbc_iv *iv,
    size_t nbytes, const void *in, void *out)
{
	const size_t bs = cbc->block_size;
	size_t tail, head;
	uint8_t last[2][CCMODE_MAX_BLOCK_SIZE];

	if (nbytes <= bs) {
		panic("uvm_crypto: CTS needs more than one block, got %zu", nbytes);
	}
	tail = (nbytes - 1) % bs + 1;
	head = nbytes - tail - bs;
	memset(last, 0, sizeof(last));
	cbc->cbc(key, iv, head / bs, in, out);
	cbc->cbc(key, iv, 1, (const uint8_t *)in + head, last[0]);
	memcpy(last[1], (const uint8_t *)in + head + bs, tail);
	cbc->cbc(key, iv, 1, last[1], last[1]);
	memcpy((uint8_t *)out + head, last[1], bs);
	memcpy((uint8_t *)out + head + bs, last[0], tail);
	return nbytes;
}

static size_t
cts3_decrypt(const struct ccmode_cbc *cbc, cccbc_ctx *key, cccbc_iv *iv,
    size_t nbytes, const void *in, void *out)
{
	const size_t bs = cbc->block_size;
	size_t tail, head;
	uint8_t stolen[CCMODE_MAX_BLOCK_SIZE], prev[CCMODE_MAX_BLOCK_SIZE];
	uint8_t plain[CCMODE_MAX_BLOCK_SIZE], next_iv[CCMODE_MAX_BLOCK_SIZE];
	cccbc_iv zero;

	if (nbytes <= bs) {
		panic("uvm_crypto: CTS needs more than one block, got %zu", nbytes);
	}
	tail = (nbytes - 1) % bs + 1;
	head = nbytes - tail - bs;
	cbc->cbc(key, iv, head / bs, in, out);

	memcpy(next_iv, (const uint8_t *)in + head, bs);
	memset(&zero, 0, sizeof(zero));
	cbc->cbc(key, &zero, 1, next_iv, stolen);
	memcpy(prev, stolen, bs);
	memcpy(prev, (const uint8_t *)in + head + bs, tail);
	cbc->cbc(key, iv, 1, prev, plain);
	memcpy((uint8_t *)out + head, plain, bs);
	xor_bytes((uint8_t *)out + head + bs, stolen, prev, tail);
	memcpy(iv, next_iv, bs);
	uvm_wipe(plain, sizeof(plain));
	uvm_wipe(stolen, sizeof(stolen));
	return nbytes;
}

#pragma mark ChaCha20-Poly1305

static void
chacha20_core(const uint32_t in[16], uint8_t out[64])
{
	static const uint8_t lanes[8][4] = {
		{ 0, 4, 8, 12 }, { 1, 5, 9, 13 }, { 2, 6, 10, 14 }, { 3, 7, 11, 15 },
		{ 0, 5, 10, 15 }, { 1, 6, 11, 12 }, { 2, 7, 8, 13 }, { 3, 4, 9, 14 },
	};
	uint32_t x[16];

	memcpy(x, in, sizeof(x));
	for (unsigned round = 0; round < 10; round++) {
		for (unsigned q = 0; q < 8; q++) {
			uint32_t *a = &x[lanes[q][0]], *b = &x[lanes[q][1]];
			uint32_t *c = &x[lanes[q][2]], *d = &x[lanes[q][3]];

			*a += *b;
			*d = rol32(*d ^ *a, 16);
			*c += *d;
			*b = rol32(*b ^ *c, 12);
			*a += *b;
			*d = rol32(*d ^ *a, 8);
			*c += *d;
			*b = rol32(*b ^ *c, 7);
		}
	}
	for (unsigned i = 0; i < 16; i++) {
		put_le32(out + 4 * i, x[i] + in[i]);
	}
	uvm_wipe(x, sizeof(x));
}

static void
chacha20_setup(uint32_t state[16], const uint8_t key[32])
{
	state[0] = 0x61707865;
	state[1] = 0x3320646e;
	state[2] = 0x79622d32;
	state[3] = 0x6b206574;
	for (unsigned i = 0; i < 8; i++) {
		state[4 + i] = le32(key + 4 * i);
	}
	state[12] = state[13] = state[14] = state[15] = 0;
}

void
uvm_chacha20_block(const uint8_t key[32], uint32_t counter,
    const uint8_t nonce[12], uint8_t out[64])
{
	uint32_t state[16];

	chacha20_setup(state, key);
	state[12] = counter;
	for (unsigned i = 0; i < 3; i++) {
		state[13 + i] = le32(nonce + 4 * i);
	}
	chacha20_core(state, out);
	uvm_wipe(state, sizeof(state));
}

static void
poly1305_init(ccpoly1305_ctx *p, const uint8_t key[32])
{
	memset(p, 0, sizeof(*p));
	p->r0 = le32(key) & 0x3ffffff;
	p->r1 = (le32(key + 3) >> 2) & 0x3ffff03;
	p->r2 = (le32(key + 6) >> 4) & 0x3ffc0ff;
	p->r3 = (le32(key + 9) >> 6) & 0x3f03fff;
	p->r4 = (le32(key + 12) >> 8) & 0x00fffff;
	p->s1 = p->r1 * 5;
	p->s2 = p->r2 * 5;
	p->s3 = p->r3 * 5;
	p->s4 = p->r4 * 5;
	memcpy(p->key, key + 16, 16);
}

static void
poly1305_block(ccpoly1305_ctx *p, const uint8_t m[16], uint32_t top_bit)
{
	uint64_t h0 = p->h0 + (le32(m) & 0x3ffffff);
	uint64_t h1 = p->h1 + ((le32(m + 3) >> 2) & 0x3ffffff);
	uint64_t h2 = p->h2 + ((le32(m + 6) >> 4) & 0x3ffffff);
	uint64_t h3 = p->h3 + (le32(m + 9) >> 6);
	uint64_t h4 = p->h4 + ((le32(m + 12) >> 8) | (top_bit << 24));
	uint64_t d0 = h0 * p->r0 + h1 * p->s4 + h2 * p->s3 + h3 * p->s2 + h4 * p->s1;
	uint64_t d1 = h0 * p->r1 + h1 * p->r0 + h2 * p->s4 + h3 * p->s3 + h4 * p->s2;
	uint64_t d2 = h0 * p->r2 + h1 * p->r1 + h2 * p->r0 + h3 * p->s4 + h4 * p->s3;
	uint64_t d3 = h0 * p->r3 + h1 * p->r2 + h2 * p->r1 + h3 * p->r0 + h4 * p->s4;
	uint64_t d4 = h0 * p->r4 + h1 * p->r3 + h2 * p->r2 + h3 * p->r1 + h4 * p->r0;

	d1 += d0 >> 26;
	d2 += d1 >> 26;
	d3 += d2 >> 26;
	d4 += d3 >> 26;
	d0 = (d0 & 0x3ffffff) + (d4 >> 26) * 5;
	d1 = (d1 & 0x3ffffff) + (d0 >> 26);
	p->h0 = d0 & 0x3ffffff;
	p->h1 = (uint32_t)d1;
	p->h2 = d2 & 0x3ffffff;
	p->h3 = d3 & 0x3ffffff;
	p->h4 = d4 & 0x3ffffff;
}

static void
poly1305_update(ccpoly1305_ctx *p, const uint8_t *in, size_t len)
{
	while (len > 0) {
		size_t n = UVM_MIN(len, 16 - p->buf_used);

		memcpy(p->buf + p->buf_used, in, n);
		p->buf_used += n;
		in += n;
		len -= n;
		if (p->buf_used == 16) {
			poly1305_block(p, p->buf, 1);
			p->buf_used = 0;
		}
	}
}

static void
poly1305_pad16(ccpoly1305_ctx *p)
{
	static const uint8_t zeros[16];

	if (p->buf_used != 0) {
		poly1305_update(p, zeros, 16 - p->buf_used);
	}
}

static void
poly1305_final(ccpoly1305_ctx *p, uint8_t tag[16])
{
	uint32_t h[5], g[5], carry, mask;
	uint64_t acc;

	if (p->buf_used != 0) {
		p->buf[p->buf_used] = 1;
		memset(p->buf + p->buf_used + 1, 0, 15 - p->buf_used);
		poly1305_block(p, p->buf, 0);
	}
	h[0] = p->h0;
	h[1] = p->h1;
	h[2] = p->h2;
	h[3] = p->h3;
	h[4] = p->h4;
	for (unsigned pass = 0; pass < 2; pass++) {
		carry = 0;
		for (unsigned i = 0; i < 5; i++) {
			h[i] += carry;
			carry = h[i] >> 26;
			h[i] &= 0x3ffffff;
		}
		h[0] += carry * 5;
	}
	h[1] += h[0] >> 26;
	h[0] &= 0x3ffffff;

	/* g = h + 5 - 2^130; select it when it did not go negative. */
	carry = 5;
	for (unsigned i = 0; i < 5; i++) {
		g[i] = h[i] + carry;
		carry = g[i] >> 26;
		g[i] &= 0x3ffffff;
	}
	mask = 0 - carry;
	for (unsigned i = 0; i < 5; i++) {
		h[i] = (h[i] & ~mask) | (g[i] & mask);
	}

	acc = (uint64_t)(h[0] | (h[1] << 26)) + le32(p->key);
	put_le32(tag, (uint32_t)acc);
	acc = (acc >> 32) + ((h[1] >> 6) | (h[2] << 20)) + (uint64_t)le32(p->key + 4);
	put_le32(tag + 4, (uint32_t)acc);
	acc = (acc >> 32) + ((h[2] >> 12) | (h[3] << 14)) + (uint64_t)le32(p->key + 8);
	put_le32(tag + 8, (uint32_t)acc);
	acc = (acc >> 32) + ((h[3] >> 18) | (h[4] << 8)) + (uint64_t)le32(p->key + 12);
	put_le32(tag + 12, (uint32_t)acc);
	uvm_wipe(p, sizeof(*p));
}

/* The layout is an empty struct in Apple's header, so any address will do. */
static const struct {
	struct ccchacha20poly1305_info info;
	uint8_t unused;
} ccp_info_storage;

static const struct ccchacha20poly1305_info *
ccp_info(void)
{
	return &ccp_info_storage.info;
}

static int
ccp_reset(__unused const struct ccchacha20poly1305_info *info, ccchacha20poly1305_ctx *ctx)
{
	ctx->chacha20_ctx.state[12] = 0;
	ctx->chacha20_ctx.leftover = 0;
	ctx->aad_nbytes = 0;
	ctx->text_nbytes = 0;
	ctx->state = CCCHACHA20POLY1305_STATE_SETNONCE;
	return 0;
}

static int
ccp_init(const struct ccchacha20poly1305_info *info, ccchacha20poly1305_ctx *ctx,
    const uint8_t *key)
{
	memset(ctx, 0, sizeof(*ctx));
	chacha20_setup(ctx->chacha20_ctx.state, key);
	return ccp_reset(info, ctx);
}

static void
ccp_begin(ccchacha20poly1305_ctx *ctx)
{
	uint8_t block[64];

	ctx->chacha20_ctx.state[12] = 0;
	chacha20_core(ctx->chacha20_ctx.state, block);
	poly1305_init(&ctx->poly1305_ctx, block);
	ctx->chacha20_ctx.state[12] = 1;
	ctx->state = CCCHACHA20POLY1305_STATE_AAD;
	uvm_wipe(block, sizeof(block));
}

static int
ccp_setnonce(__unused const struct ccchacha20poly1305_info *info,
    ccchacha20poly1305_ctx *ctx, const uint8_t *nonce)
{
	if (ctx->state != CCCHACHA20POLY1305_STATE_SETNONCE) {
		return CCERR_CALL_SEQUENCE;
	}
	for (unsigned i = 0; i < 3; i++) {
		ctx->chacha20_ctx.state[13 + i] = le32(nonce + 4 * i);
	}
	ccp_begin(ctx);
	return 0;
}

static int
ccp_incnonce(__unused const struct ccchacha20poly1305_info *info,
    ccchacha20poly1305_ctx *ctx, uint8_t *nonce)
{
	uint32_t *n = &ctx->chacha20_ctx.state[13];

	if (ctx->state != CCCHACHA20POLY1305_STATE_SETNONCE) {
		return CCERR_CALL_SEQUENCE;
	}
	if (++n[1] == 0) {
		n[2]++;
	}
	for (unsigned i = 0; i < 3; i++) {
		put_le32(nonce + 4 * i, n[i]);
	}
	ccp_begin(ctx);
	return 0;
}

static int
ccp_aad(__unused const struct ccchacha20poly1305_info *info,
    ccchacha20poly1305_ctx *ctx, size_t nbytes, const void *aad)
{
	if (ctx->state != CCCHACHA20POLY1305_STATE_AAD) {
		return CCERR_CALL_SEQUENCE;
	}
	poly1305_update(&ctx->poly1305_ctx, aad, nbytes);
	ctx->aad_nbytes += nbytes;
	return 0;
}

static int
ccp_enter_text(ccchacha20poly1305_ctx *ctx, uint8_t state, size_t nbytes)
{
	if (ctx->state == CCCHACHA20POLY1305_STATE_AAD) {
		poly1305_pad16(&ctx->poly1305_ctx);
		ctx->state = state;
	}
	if (ctx->state != state) {
		return CCERR_CALL_SEQUENCE;
	}
	if (nbytes > CCCHACHA20POLY1305_TEXT_MAX_NBYTES - ctx->text_nbytes) {
		return CCERR_PARAMETER;
	}
	ctx->text_nbytes += nbytes;
	return 0;
}

static void
ccp_xor_stream(ccchacha20_ctx *c, size_t nbytes, const uint8_t *in, uint8_t *out)
{
	while (nbytes > 0) {
		size_t n;

		if (c->leftover == 0) {
			chacha20_core(c->state, c->buffer);
			c->state[12]++;
			c->leftover = sizeof(c->buffer);
		}
		n = UVM_MIN(nbytes, c->leftover);
		xor_bytes(out, in, c->buffer + sizeof(c->buffer) - c->leftover, n);
		c->leftover -= n;
		in += n;
		out += n;
		nbytes -= n;
	}
}

static int
ccp_encrypt(__unused const struct ccchacha20poly1305_info *info,
    ccchacha20poly1305_ctx *ctx, size_t nbytes, const void *ptext, void *ctext)
{
	int rc = ccp_enter_text(ctx, CCCHACHA20POLY1305_STATE_ENCRYPT, nbytes);

	if (rc != 0) {
		return rc;
	}
	ccp_xor_stream(&ctx->chacha20_ctx, nbytes, ptext, ctext);
	poly1305_update(&ctx->poly1305_ctx, ctext, nbytes);
	return 0;
}

static int
ccp_decrypt(__unused const struct ccchacha20poly1305_info *info,
    ccchacha20poly1305_ctx *ctx, size_t nbytes, const void *ctext, void *ptext)
{
	int rc = ccp_enter_text(ctx, CCCHACHA20POLY1305_STATE_DECRYPT, nbytes);

	if (rc != 0) {
		return rc;
	}
	poly1305_update(&ctx->poly1305_ctx, ctext, nbytes);
	ccp_xor_stream(&ctx->chacha20_ctx, nbytes, ctext, ptext);
	return 0;
}

static int
ccp_compute_tag(ccchacha20poly1305_ctx *ctx, uint8_t state, uint8_t tag[16])
{
	uint8_t lengths[16];
	int rc = ccp_enter_text(ctx, state, 0);

	if (rc != 0) {
		return rc;
	}
	poly1305_pad16(&ctx->poly1305_ctx);
	put_le64(lengths, ctx->aad_nbytes);
	put_le64(lengths + 8, ctx->text_nbytes);
	poly1305_update(&ctx->poly1305_ctx, lengths, sizeof(lengths));
	poly1305_final(&ctx->poly1305_ctx, tag);
	ctx->state = CCCHACHA20POLY1305_STATE_FINAL;
	return 0;
}

static int
ccp_finalize(__unused const struct ccchacha20poly1305_info *info,
    ccchacha20poly1305_ctx *ctx, uint8_t *tag)
{
	return ccp_compute_tag(ctx, CCCHACHA20POLY1305_STATE_ENCRYPT, tag);
}

static int
ccp_verify(__unused const struct ccchacha20poly1305_info *info,
    ccchacha20poly1305_ctx *ctx, const uint8_t *tag)
{
	uint8_t computed[16];
	int rc = ccp_compute_tag(ctx, CCCHACHA20POLY1305_STATE_DECRYPT, computed);

	if (rc != 0) {
		return rc;
	}
	return ct_differs(computed, tag, 16) ? CCERR_INTEGRITY : 0;
}

static const struct ccchacha20poly1305_fns uvm_ccp_fns = {
	.info = ccp_info,
	.init = ccp_init,
	.reset = ccp_reset,
	.setnonce = ccp_setnonce,
	.incnonce = ccp_incnonce,
	.aad = ccp_aad,
	.encrypt = ccp_encrypt,
	.finalize = ccp_finalize,
	.decrypt = ccp_decrypt,
	.verify = ccp_verify,
};

#pragma mark Unimplemented algorithms

static int
des_ecb_init(__unused const struct ccmode_ecb *mode, __unused ccecb_ctx *ctx,
    __unused size_t key_len, __unused const void *key)
{
	panic("uvm_crypto: %s not implemented", "DES-ECB key setup");
}

static int
des_ecb_crypt(__unused const ccecb_ctx *ctx, __unused size_t nblocks,
    __unused const void *in, __unused void *out)
{
	panic("uvm_crypto: %s not implemented", "DES-ECB");
}

static void
des_ecb_roundkey(__unused const ccecb_ctx *ctx, __unused unsigned r, __unused void *key)
{
	panic("uvm_crypto: %s not implemented", "DES round keys");
}

static int
des_cbc_init(__unused const struct ccmode_cbc *mode, __unused cccbc_ctx *ctx,
    __unused size_t key_len, __unused const void *key)
{
	panic("uvm_crypto: %s not implemented", "DES-CBC key setup");
}

static int
des_cbc_crypt(__unused const cccbc_ctx *ctx, __unused cccbc_iv *iv,
    __unused size_t nblocks, __unused const void *in, __unused void *out)
{
	panic("uvm_crypto: %s not implemented", "DES-CBC");
}

static const struct ccmode_ecb uvm_des_ecb = {
	.size = 16,
	.block_size = 8,
	.init = des_ecb_init,
	.ecb = des_ecb_crypt,
	.roundkey = des_ecb_roundkey,
	.impl = CC_IMPL_UNKNOWN,
};

static const struct ccmode_cbc uvm_des_cbc = {
	.size = 16,
	.block_size = 8,
	.init = des_cbc_init,
	.cbc = des_cbc_crypt,
};

static int
des_key_is_weak(__unused void *key, __unused unsigned long length)
{
	panic("uvm_crypto: %s not implemented", "DES weak key check");
}

static void
des_key_set_odd_parity(void *key, unsigned long length)
{
	uint8_t *k = key;

	for (unsigned long i = 0; i < length; i++) {
		k[i] = (uint8_t)((k[i] & 0xfe) | (~__builtin_popcount(k[i] >> 1) & 1));
	}
}

static int
rsa_make_pub_stub(__unused ccrsa_pub_ctx_t pubk, __unused size_t exp_nbytes,
    __unused const uint8_t *exp, __unused size_t mod_nbytes, __unused const uint8_t *mod)
{
	panic("uvm_crypto: %s not implemented", "RSA public key setup");
}

static int
rsa_verify_stub(__unused ccrsa_pub_ctx_t key, __unused const uint8_t *oid,
    __unused size_t digest_len, __unused const uint8_t *digest,
    __unused size_t sig_len, __unused const uint8_t *sig, __unused bool *valid)
{
	panic("uvm_crypto: %s not implemented", "RSA signature check");
}

#pragma mark Random numbers

static int
rng_generate(__unused struct ccrng_state *rng, size_t outlen, void *out)
{
	uvm_random(out, outlen);
	return 0;
}

static struct ccrng_state uvm_rng = {
	.generate = rng_generate,
};

static struct ccrng_state *
rng_get(int *error)
{
	if (error != NULL) {
		*error = 0;
	}
	return &uvm_rng;
}

/* kmem calls this generator with its own locks held, so it may not take any. */
struct uvm_kmem_rng {
	uint8_t key[32];
	uint64_t counter;
	uint32_t used;
	uint8_t buf[64];
};

static size_t
kmem_rng_ctx_size(void)
{
	_Static_assert(sizeof(struct uvm_kmem_rng) <= CRYPTO_RANDOM_MAX_CTX_SIZE,
	    "kmem generator context too large");
	return sizeof(struct uvm_kmem_rng);
}

static void
kmem_rng_init(crypto_random_ctx_t ctx)
{
	struct uvm_kmem_rng *r = ctx;

	memset(r, 0, sizeof(*r));
	uvm_random(r->key, sizeof(r->key));
	r->used = sizeof(r->buf);
}

static void
rng_ctx_generate(crypto_random_ctx_t ctx, void *random, size_t size)
{
	struct uvm_kmem_rng *r = ctx;
	uint8_t *out = random;

	while (size > 0) {
		uint32_t used = r->used;
		size_t n;

		if (used >= sizeof(r->buf)) {
			uint8_t nonce[12] = { 0 };

			put_le64(nonce, ++r->counter);
			uvm_chacha20_block(r->key, 0, nonce, r->buf);
			used = 0;
		}
		n = UVM_MIN(size, sizeof(r->buf) - used);
		memcpy(out, r->buf + used, n);
		memset(r->buf + used, 0, n);
		r->used = used + (uint32_t)n;
		out += n;
		size -= n;
	}
}

static void
rng_ctx_uniform(crypto_random_ctx_t ctx, uint64_t bound, uint64_t *random)
{
	uint64_t v, reject;

	if (bound == 0) {
		panic("uvm_crypto: random_uniform with a zero bound");
	}
	reject = (0 - bound) % bound;
	do {
		rng_ctx_generate(ctx, &v, sizeof(v));
	} while (v < reject);
	*random = v % bound;
}

#pragma mark Algorithm-selected digest and HMAC interfaces

static const struct ccdigest_info *
alg_info(crypto_digest_alg_t alg)
{
	switch (alg) {
	case CRYPTO_DIGEST_ALG_MD5:
		return &uvm_md5_di;
	case CRYPTO_DIGEST_ALG_SHA1:
		return &uvm_sha1_di;
	case CRYPTO_DIGEST_ALG_SHA256:
		return &uvm_sha256_di;
	case CRYPTO_DIGEST_ALG_SHA384:
		return &uvm_sha384_di;
	case CRYPTO_DIGEST_ALG_SHA512:
		return &uvm_sha512_di;
	default:
		panic("uvm_crypto: unknown digest algorithm %u", (unsigned)alg);
	}
}

static const struct ccdigest_info *
alg_info_checked(crypto_digest_alg_t alg, size_t ctx_size, bool hmac)
{
	const struct ccdigest_info *di = alg_info(alg);
	size_t need = hmac ? cchmac_di_size(di) : ccdigest_di_size(di);

	if (ctx_size < need) {
		panic("uvm_crypto: context of %zu bytes, need %zu", ctx_size, need);
	}
	return di;
}

static void
check_output_size(const struct ccdigest_info *di, size_t size)
{
	if (size > di->output_size) {
		panic("uvm_crypto: %zu bytes asked of a %zu byte digest", size, di->output_size);
	}
}

static size_t
alg_digest_ctx_size(crypto_digest_alg_t alg)
{
	return ccdigest_di_size(alg_info(alg));
}

static void
alg_digest_init(crypto_digest_alg_t alg, void *ctx, size_t ctx_size)
{
	digest_init(alg_info_checked(alg, ctx_size, false), ctx);
}

static void
alg_digest_update(crypto_digest_alg_t alg, void *ctx, size_t ctx_size,
    const void *data, size_t data_size)
{
	digest_update(alg_info_checked(alg, ctx_size, false), ctx, data_size, data);
}

static void
alg_digest_final(crypto_digest_alg_t alg, void *ctx, size_t ctx_size,
    void *digest, size_t digest_size)
{
	const struct ccdigest_info *di = alg_info_checked(alg, ctx_size, false);
	uint8_t out[MAX_DIGEST_OUTPUT_SIZE];

	check_output_size(di, digest_size);
	di->final(di, ctx, out);
	memcpy(digest, out, digest_size);
}

static void
alg_digest(crypto_digest_alg_t alg, const void *data, size_t data_size,
    void *digest, size_t digest_size)
{
	const struct ccdigest_info *di = alg_info(alg);
	uint8_t out[MAX_DIGEST_OUTPUT_SIZE];

	check_output_size(di, digest_size);
	digest_oneshot(di, data_size, data, out);
	memcpy(digest, out, digest_size);
}

static size_t
alg_hmac_ctx_size(crypto_digest_alg_t alg)
{
	return cchmac_di_size(alg_info(alg));
}

static void
alg_hmac_init(crypto_digest_alg_t alg, void *ctx, size_t ctx_size,
    const void *key, size_t key_size)
{
	hmac_init(alg_info_checked(alg, ctx_size, true), ctx, key_size, key);
}

static void
alg_hmac_update(crypto_digest_alg_t alg, void *ctx, size_t ctx_size,
    const void *data, size_t data_size)
{
	hmac_update(alg_info_checked(alg, ctx_size, true), ctx, data_size, data);
}

static void
alg_hmac_final_generate(crypto_digest_alg_t alg, void *ctx, size_t ctx_size,
    void *tag, size_t tag_size)
{
	const struct ccdigest_info *di = alg_info_checked(alg, ctx_size, true);
	uint8_t out[MAX_DIGEST_OUTPUT_SIZE];

	check_output_size(di, tag_size);
	hmac_final(di, ctx, out);
	memcpy(tag, out, tag_size);
}

static bool
alg_hmac_final_verify(crypto_digest_alg_t alg, void *ctx, size_t ctx_size,
    const void *tag, size_t tag_size)
{
	uint8_t out[MAX_DIGEST_OUTPUT_SIZE];

	alg_hmac_final_generate(alg, ctx, ctx_size, out, tag_size);
	return tag_size != 0 && !ct_differs(out, tag, tag_size);
}

static void
alg_hmac_generate(crypto_digest_alg_t alg, const void *key, size_t key_size,
    const void *data, size_t data_size, void *tag, size_t tag_size)
{
	const struct ccdigest_info *di = alg_info(alg);
	uint8_t out[MAX_DIGEST_OUTPUT_SIZE];

	check_output_size(di, tag_size);
	hmac_oneshot(di, key_size, key, data_size, data, out);
	memcpy(tag, out, tag_size);
}

static bool
alg_hmac_verify(crypto_digest_alg_t alg, const void *key, size_t key_size,
    const void *data, size_t data_size, const void *tag, size_t tag_size)
{
	uint8_t out[MAX_DIGEST_OUTPUT_SIZE];

	alg_hmac_generate(alg, key, key_size, data, data_size, out, tag_size);
	return tag_size != 0 && !ct_differs(out, tag, tag_size);
}

#pragma mark Registration

static struct crypto_functions uvm_functions = {
	.ccdigest_init_fn = digest_init,
	.ccdigest_update_fn = digest_update,
	.ccdigest_final_fn = digest_final,
	.ccdigest_fn = digest_oneshot,
	.ccmd5_di = &uvm_md5_di,
	.ccsha1_di = &uvm_sha1_di,
	.ccsha256_di = &uvm_sha256_di,
	.ccsha384_di = &uvm_sha384_di,
	.ccsha512_di = &uvm_sha512_di,

	.cchmac_init_fn = hmac_init,
	.cchmac_update_fn = hmac_update,
	.cchmac_final_fn = hmac_final,
	.cchmac_fn = hmac_oneshot,

	.ccaes_ecb_encrypt = &uvm_aes_ecb_encrypt,
	.ccaes_ecb_decrypt = &uvm_aes_ecb_decrypt,
	.ccaes_cbc_encrypt = &uvm_aes_cbc_encrypt,
	.ccaes_cbc_decrypt = &uvm_aes_cbc_decrypt,
	.ccaes_ctr_crypt = &uvm_aes_ctr,
	.ccaes_xts_encrypt = &uvm_aes_xts_encrypt,
	.ccaes_xts_decrypt = &uvm_aes_xts_decrypt,
	.ccaes_gcm_encrypt = &uvm_aes_gcm_encrypt,
	.ccaes_gcm_decrypt = &uvm_aes_gcm_decrypt,
	.ccgcm_init_with_iv_fn = gcm_init_with_iv,
	.ccgcm_inc_iv_fn = gcm_inc_iv,

	.ccchacha20poly1305_fns = &uvm_ccp_fns,

	.ccdes_ecb_encrypt = &uvm_des_ecb,
	.ccdes_ecb_decrypt = &uvm_des_ecb,
	.ccdes_cbc_encrypt = &uvm_des_cbc,
	.ccdes_cbc_decrypt = &uvm_des_cbc,
	.cctdes_ecb_encrypt = &uvm_des_ecb,
	.cctdes_ecb_decrypt = &uvm_des_ecb,
	.cctdes_cbc_encrypt = &uvm_des_cbc,
	.cctdes_cbc_decrypt = &uvm_des_cbc,
	.ccdes_key_is_weak_fn = des_key_is_weak,
	.ccdes_key_set_odd_parity_fn = des_key_set_odd_parity,
	.ccpad_cts3_encrypt_fn = cts3_encrypt,
	.ccpad_cts3_decrypt_fn = cts3_decrypt,

	.ccrng_fn = rng_get,

	.ccrsa_make_pub_fn = rsa_make_pub_stub,
	.ccrsa_verify_pkcs1v15_fn = rsa_verify_stub,

	.random_generate_fn = rng_ctx_generate,
	.random_uniform_fn = rng_ctx_uniform,
	.random_kmem_ctx_size_fn = kmem_rng_ctx_size,
	.random_kmem_init_fn = kmem_rng_init,

	.digest_ctx_size_fn = alg_digest_ctx_size,
	.digest_init_fn = alg_digest_init,
	.digest_update_fn = alg_digest_update,
	.digest_final_fn = alg_digest_final,
	.digest_fn = alg_digest,

	.hmac_ctx_size_fn = alg_hmac_ctx_size,
	.hmac_init_fn = alg_hmac_init,
	.hmac_update_fn = alg_hmac_update,
	.hmac_final_generate_fn = alg_hmac_final_generate,
	.hmac_final_verify_fn = alg_hmac_final_verify,
	.hmac_generate_fn = alg_hmac_generate,
	.hmac_verify_fn = alg_hmac_verify,
};

void
uvm_crypto_register(void)
{
	aes_build_tables();
	if (register_crypto_functions(&uvm_functions) != 0) {
		panic("uvm_crypto: crypto functions already registered");
	}
}

#ifndef UVM_SELFTEST
STARTUP(SYSCTL, STARTUP_RANK_LATE_NTH(0), uvm_crypto_register);
#endif
