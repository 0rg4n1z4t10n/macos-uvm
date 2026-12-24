/* wrappertest.c: drives the shims through XNU's own libkern/crypto wrappers and context types. */
#include "selftest_shim.h"
#include <corecrypto/cckprng.h>
#include <libkern/crypto/register_crypto.h>
#include <libkern/crypto/crypto_internal.h>
#include <libkern/crypto/aes.h>
#include <libkern/crypto/aesxts.h>
#include <libkern/crypto/chacha20poly1305.h>
#include <libkern/crypto/md5.h>
#include <libkern/crypto/rand.h>
#include <libkern/crypto/sha1.h>
#include <libkern/crypto/sha2.h>
#include "../uvm_crypto.h"

static unsigned checks, failures;

boolean_t
ml_set_interrupts_enabled(boolean_t enable)
{
	static boolean_t state = TRUE;
	boolean_t old = state;

	state = enable;
	return old;
}

void
register_and_init_prng(__unused struct cckprng_ctx *ctx, __unused const struct cckprng_funcs *funcs)
{
}

void
read_frandom(void *buffer, unsigned len)
{
	static uint8_t next;

	memset(buffer, ++next, len);
}

void
ccmode_gcm_mult_h(void)
{
	panic("ccgcm.c's internal multiply is not part of this test");
}

static void
expect(const char *name, const void *got, const char *hex)
{
	const uint8_t *p = got;

	checks++;
	for (size_t i = 0; hex[2 * i] != '\0'; i++) {
		unsigned v;

		sscanf(hex + 2 * i, "%2x", &v);
		if (v != p[i]) {
			failures++;
			printf("FAIL %s at byte %zu\n", name, i);
			return;
		}
	}
}

static void
report(const char *name, bool ok)
{
	checks++;
	if (!ok) {
		failures++;
		printf("FAIL %s\n", name);
	}
}

#define MESSAGE "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"

static void
test_digests(void)
{
	static uint8_t million[1000000];
	uint8_t out[64];
	MD5_CTX md5;
	SHA1_CTX sha1;
	SHA256_CTX sha256;
	SHA384_CTX sha384;
	SHA512_CTX sha512;

	memset(million, 'a', sizeof(million));
	for (unsigned step = 1; step < 1000; step = step * 3 + 1) {
		MD5Init(&md5);
		SHA1Init(&sha1);
		SHA256_Init(&sha256);
		SHA384_Init(&sha384);
		SHA512_Init(&sha512);
		for (size_t off = 0; off < sizeof(million); off += step) {
			size_t n = sizeof(million) - off < step ? sizeof(million) - off : step;

			MD5Update(&md5, million + off, (unsigned)n);
			SHA1Update(&sha1, million + off, n);
			SHA256_Update(&sha256, million + off, n);
			SHA384_Update(&sha384, million + off, n);
			SHA512_Update(&sha512, million + off, n);
		}
		MD5Final(out, &md5);
		expect("MD5", out, "7707d6ae4e027c70eea2a935c2296f21");
		SHA1Final(out, &sha1);
		expect("SHA1", out, "34aa973cd4c4daa4f61eeb2bdbad27316534016f");
		SHA256_Final(out, &sha256);
		expect("SHA256", out, "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0");
		SHA384_Final(out, &sha384);
		expect("SHA384", out, "9d0e1809716474cb086e834e310a4a1ced149e9c00f248527972cec5704c2a5b"
		    "07b8b3dc38ecc4ebae97ddd87f3d8985");
		SHA512_Final(out, &sha512);
		expect("SHA512", out, "e718483d0ce769644e2e42c7bc15b4638e1f98b13b2044285632a803afa973eb"
		    "de0ff244877ea60a4cb0432ce577c31beb009c5c2c49aa2e4eadb217ad8cc09b");
	}
}

static void
test_aes(void)
{
	aes_encrypt_ctx enc;
	aes_decrypt_ctx dec;
	symmetric_xts xts;
	ccgcm_ctx_decl(g_crypto_funcs->ccaes_gcm_encrypt->size, gcm);
	uint8_t key[32], iv[16] = { 0 }, text[4096], buf[4096], back[4096], tag[16];

	for (unsigned i = 0; i < sizeof(key); i++) {
		key[i] = (uint8_t)i;
	}
	for (unsigned i = 0; i < 16; i++) {
		text[i] = (uint8_t)(i * 0x11);
	}
	aes_encrypt_key256(key, &enc);
	aes_encrypt_cbc(text, iv, 1, buf, &enc);
	expect("aes_encrypt_cbc", buf, "8ea2b7ca516745bfeafc49904b496089");
	aes_decrypt_key256(key, &dec);
	aes_decrypt_cbc(buf, iv, 1, back, &dec);
	report("aes_decrypt_cbc", memcmp(back, text, 16) == 0);

	for (unsigned i = 0; i < sizeof(text); i++) {
		text[i] = (uint8_t)i;
	}
	report("xts_start", xts_start(0, NULL, (const uint8_t *)"\x27\x18\x28\x18\x28\x45\x90\x45\x23\x53\x60\x28\x74\x71\x35\x26", 16,
	    (const uint8_t *)"\x31\x41\x59\x26\x53\x58\x97\x93\x23\x84\x62\x64\x33\x83\x27\x95", 16, 0, 0, &xts) == 0);
	xts_encrypt(text, sizeof(text), buf, iv, &xts);
	expect("xts_encrypt", buf, "27a7479befa1d476489f308cd4cfa6e2a96e4bbe3208ff25287dd3819616e89c");
	xts_decrypt(buf, sizeof(buf), back, iv, &xts);
	report("xts_decrypt", memcmp(back, text, sizeof(text)) == 0);
	xts_done(&xts);

	memset(key, 0, sizeof(key));
	memset(buf, 0, 16);
	aes_encrypt_key_gcm(key, 16, gcm);
	report("gcm iv", aes_encrypt_set_iv_gcm(iv, 12, gcm) == 0);
	aes_encrypt_gcm(buf, 16, buf, gcm);
	report("gcm finalize", aes_encrypt_finalize_gcm(tag, 16, gcm) == 0);
	expect("gcm ciphertext", buf, "0388dace60b6a392f328c2b971b2fe78");
	expect("gcm tag", tag, "ab6e47d42cec13bdf53a67b21257bddf");
}

static void
test_random(void)
{
	uint64_t ctx[CRYPTO_RANDOM_MAX_CTX_SIZE / 8], v = 99;
	uint8_t bytes[100];

	report("kmem context size", crypto_random_kmem_ctx_size() <= sizeof(ctx));
	crypto_random_kmem_init(ctx);
	for (unsigned i = 0; i < 1000; i++) {
		crypto_random_uniform(ctx, 7, &v);
		report("crypto_random_uniform", v < 7);
	}
	crypto_random_generate(ctx, bytes, sizeof(bytes));
	report("cc_rand_generate", cc_rand_generate(bytes, sizeof(bytes)) == 0);
}

int
main(void)
{
	uvm_crypto_register();
	report("registered", g_crypto_funcs != NULL && crypto_init);
	test_digests();
	test_aes();
	test_random();
	printf("through XNU's wrappers: %u checks, %u failures\n", checks, failures);
	return failures != 0;
}
