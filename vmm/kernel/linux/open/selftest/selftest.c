/* selftest.c: checks uvm_crypto.c and uvm_prng.c against published test vectors. */
#include "selftest_shim.h"
#include <libkern/crypto/register_crypto.h>
#include <libkern/crypto/aes.h>
#include <libkern/crypto/aesxts.h>
#include <libkern/crypto/sha2.h>
#include <corecrypto/cckprng.h>
#include "../uvm_crypto.h"

static crypto_functions_t F;
static struct cckprng_ctx *prng_ctx;
static struct cckprng_funcs prng_funcs;
static unsigned current_cpu;
static boolean_t interrupts = TRUE;
static unsigned entropy_calls;
static unsigned checks, failures;

boolean_t
ml_set_interrupts_enabled(boolean_t enable)
{
	boolean_t old = interrupts;

	interrupts = enable;
	return old;
}

int
register_crypto_functions(const crypto_functions_t funcs)
{
	if (F != NULL) {
		return -1;
	}
	F = funcs;
	return 0;
}

static int32_t
fake_entropy(size_t *nbytes, void *entropy, __unused void *arg)
{
	memset(entropy, 0x42, 64);
	*nbytes = 64;
	entropy_calls++;
	return 600;
}

void
register_and_init_prng(struct cckprng_ctx *ctx, const struct cckprng_funcs *funcs)
{
	uint8_t seed[64] = { 1 };
	uint64_t nonce = 7;

	prng_ctx = ctx;
	prng_funcs = *funcs;
	prng_funcs.init_with_getentropy(ctx, MAX_CPUS, sizeof(seed), seed, sizeof(nonce),
	    &nonce, fake_entropy, NULL);
	prng_funcs.initgen(ctx, 0);
}

void
read_frandom(void *buffer, unsigned len)
{
	uint8_t *out = buffer;

	while (len > 0) {
		unsigned n = len < CCKPRNG_GENERATE_MAX_NBYTES ? len : CCKPRNG_GENERATE_MAX_NBYTES;

		prng_funcs.generate(prng_ctx, current_cpu, n, out);
		out += n;
		len -= n;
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

static size_t
unhex(const char *hex, uint8_t *out)
{
	size_t n = 0;

	for (; hex[0] != '\0'; hex += 2) {
		unsigned v;

		while (*hex == ' ') {
			hex++;
		}
		if (sscanf(hex, "%2x", &v) != 1) {
			abort();
		}
		out[n++] = (uint8_t)v;
	}
	return n;
}

static void
expect(const char *name, const void *got, const char *hex)
{
	uint8_t want[512];
	size_t n = unhex(hex, want);
	bool ok = memcmp(got, want, n) == 0;

	report(name, ok);
	if (!ok) {
		printf("  want %s\n  got  ", hex);
		for (size_t i = 0; i < n; i++) {
			printf("%02x", ((const uint8_t *)got)[i]);
		}
		printf("\n");
	}
}

static const struct ccdigest_info *
info_for(const char *name)
{
	return strcmp(name, "md5") == 0 ? F->ccmd5_di :
	       strcmp(name, "sha1") == 0 ? F->ccsha1_di :
	       strcmp(name, "sha256") == 0 ? F->ccsha256_di :
	       strcmp(name, "sha384") == 0 ? F->ccsha384_di : F->ccsha512_di;
}

static void
check_digest(const char *alg, const void *data, size_t len, const char *hex)
{
	const struct ccdigest_info *di = info_for(alg);
	uint8_t out[64], *copy = malloc(len + 1);
	ccdigest_ctx_t ctx = aligned_alloc(16, 256);
	char name[96];

	memcpy(copy, data, len);
	F->ccdigest_fn(di, len, copy, out);
	snprintf(name, sizeof(name), "%s, %zu bytes", alg, len);
	expect(name, out, hex);

	for (size_t step = 1; step <= 200; step = step * 2 + 1) {
		F->ccdigest_init_fn(di, ctx);
		for (size_t off = 0; off < len; off += step) {
			size_t n = len - off < step ? len - off : step;
			F->ccdigest_update_fn(di, ctx, n, copy + off);
		}
		memset(out, 0, sizeof(out));
		F->ccdigest_final_fn(di, ctx, out);
		snprintf(name, sizeof(name), "%s, %zu bytes in steps of %zu", alg, len, step);
		expect(name, out, hex);
	}
	free(copy);
	free(ctx);
}

static void
test_digests(void)
{
	static const char two_block[] = "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq";
	static const char long_msg[] = "abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmn"
	    "hijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu";
	char *million = malloc(1000000);

	memset(million, 'a', 1000000);
	check_digest("md5", "", 0, "d41d8cd98f00b204e9800998ecf8427e");
	check_digest("md5", "abc", 3, "900150983cd24fb0d6963f7d28e17f72");
	check_digest("md5", "12345678901234567890123456789012345678901234567890123456789012345678901234567890",
	    80, "57edf4a22be3c955ac49da2e2107b67a");
	check_digest("sha1", "", 0, "da39a3ee5e6b4b0d3255bfef95601890afd80709");
	check_digest("sha1", "abc", 3, "a9993e364706816aba3e25717850c26c9cd0d89d");
	check_digest("sha1", two_block, 56, "84983e441c3bd26ebaae4aa1f95129e5e54670f1");
	check_digest("sha1", million, 1000000, "34aa973cd4c4daa4f61eeb2bdbad27316534016f");
	check_digest("sha256", "", 0, "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
	check_digest("sha256", "abc", 3, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
	check_digest("sha256", two_block, 56, "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1");
	check_digest("sha256", million, 1000000, "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0");
	check_digest("sha384", "abc", 3, "cb00753f45a35e8bb5a03d699ac65007272c32ab0eded1631a8b605a43ff5bed"
	    "8086072ba1e7cc2358baeca134c825a7");
	check_digest("sha384", long_msg, 112, "09330c33f71147e83d192fc782cd1b4753111b173b3b05d22fa08086e3b0f712"
	    "fcc7c71a557e2db966c3e9fa91746039");
	check_digest("sha512", "abc", 3, "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a"
	    "2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f");
	check_digest("sha512", long_msg, 112, "8e959b75dae313da8cf4f72814fc143f8f7779c6eb9f7fa17299aeadb6889018"
	    "501d289e4900f7e4331b99dec4b5433ac7d329eeb6dd26545e96e55b874be909");
	free(million);

	report("SHA256_CTX fits", ccdigest_di_size(F->ccsha256_di) <= sizeof(SHA256_CTX));
	report("SHA384_CTX fits", ccdigest_di_size(F->ccsha384_di) <= sizeof(SHA384_CTX));
	report("SHA512_CTX fits", ccdigest_di_size(F->ccsha512_di) <= sizeof(SHA512_CTX));
}

static void
check_hmac(const char *alg, const char *key_hex, const char *data_hex, const char *hex)
{
	const struct ccdigest_info *di = info_for(alg);
	uint8_t key[256], data[256], out[64];
	size_t key_len = unhex(key_hex, key), data_len = unhex(data_hex, data);
	cchmac_ctx_t ctx = aligned_alloc(16, 512);

	F->cchmac_fn(di, key_len, key, data_len, data, out);
	expect("hmac one-shot", out, hex);
	F->cchmac_init_fn(di, ctx, key_len, key);
	F->cchmac_update_fn(di, ctx, data_len / 2, data);
	F->cchmac_update_fn(di, ctx, data_len - data_len / 2, data + data_len / 2);
	memset(out, 0, sizeof(out));
	F->cchmac_final_fn(di, ctx, out);
	expect("hmac incremental", out, hex);
	free(ctx);
}

static char *
repeat(const char *byte, unsigned count)
{
	static char buffers[4][600];
	static unsigned next;
	char *b = buffers[next++ % 4];

	b[0] = '\0';
	while (count-- > 0) {
		strcat(b, byte);
	}
	return b;
}

static void
test_hmac(void)
{
	const char *hi = "4869205468657265";
	const char *jefe = "4a656665";
	const char *what = "7768617420646f2079612077616e7420666f72206e6f7468696e673f";
	const char *larger = "54657374205573696e67204c6172676572205468616e20426c6f636b2d53697a65204b6579202d2048617368204b6579204669727374";

	check_hmac("md5", repeat("0b", 16), hi, "9294727a3638bb1c13f48ef8158bfc9d");
	check_hmac("md5", jefe, what, "750c783e6ab0b503eaa86e310a5db738");
	check_hmac("md5", repeat("aa", 80), larger, "6b1ab7fe4bd7bf8f0b62e6ce61b9d0cd");
	check_hmac("sha1", repeat("0b", 20), hi, "b617318655057264e28bc0b6fb378c8ef146be00");
	check_hmac("sha1", jefe, what, "effcdf6ae5eb2fa2d27416d5f184df9c259a7c79");
	check_hmac("sha1", repeat("aa", 80), larger, "aa4ae5e15272d00e95705637ce8a3b55ed402112");
	check_hmac("sha256", repeat("0b", 20), hi, "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7");
	check_hmac("sha256", jefe, what, "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843");
	check_hmac("sha256", repeat("aa", 131), larger, "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54");
	check_hmac("sha384", repeat("0b", 20), hi, "afd03944d84895626b0825f4ab46907f15f9dadbe4101ec682aa034c7cebc59c"
	    "faea9ea9076ede7f4af152e8b2fa9cb6");
	check_hmac("sha384", jefe, what, "af45d2e376484031617f78d2b58a6b1b9c7ef464f5a01b47e42ec3736322445e"
	    "8e2240ca5e69e2c78b3239ecfab21649");
	check_hmac("sha512", repeat("0b", 20), hi, "87aa7cdea5ef619d4ff0b4241a1d6cb02379f4e2ce4ec2787ad0b30545e17cde"
	    "daa833b7d6b8a702038b274eaea3f4e4be9d914eeb61f1702e696c203a126854");
	check_hmac("sha512", jefe, what, "164b7a7bfcf819e2e395fbe73b56e0a387bd64222e831fd610270cd7ea250554"
	    "9758bf75c05a994a6d034f65f8f0e6fdcaeab1a34d4a6b4b636e070a38bce737");
	check_hmac("sha512", repeat("aa", 131), larger, "80b24263c7c1a3ebb71493c1dd7be8b49b46d1f41b4aeec1121b013783f8f352"
	    "6b56d037e05f2598bd0fd2215d6a1e5295e64f73f63f0aec8b915a985d786598");
}

static void
check_ecb(const char *key_hex, const char *ct_hex)
{
	uint8_t key[32], pt[16], buf[16];
	size_t key_len = unhex(key_hex, key);
	ccecb_ctx *ctx = aligned_alloc(16, 512);

	unhex("00112233445566778899aabbccddeeff", pt);
	F->ccaes_ecb_encrypt->init(F->ccaes_ecb_encrypt, ctx, key_len, key);
	F->ccaes_ecb_encrypt->ecb(ctx, 1, pt, buf);
	expect("aes-ecb encrypt", buf, ct_hex);
	F->ccaes_ecb_decrypt->init(F->ccaes_ecb_decrypt, ctx, key_len * 8, key);
	F->ccaes_ecb_decrypt->ecb(ctx, 1, buf, buf);
	expect("aes-ecb decrypt", buf, "00112233445566778899aabbccddeeff");
	free(ctx);
}

#define SP800_PT "6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51" \
	"30c81c46a35ce411e5fbc1191a0a52eff69f2445df4f9b17ad2b417be66c3710"

static void
check_cbc(const char *key_hex, const char *ct_hex)
{
	uint8_t key[32], buf[64];
	size_t key_len = unhex(key_hex, key);
	cccbc_ctx *ctx = aligned_alloc(16, 512);
	cccbc_iv iv;

	unhex(SP800_PT, buf);
	unhex("000102030405060708090a0b0c0d0e0f", iv.b);
	F->ccaes_cbc_encrypt->init(F->ccaes_cbc_encrypt, ctx, key_len, key);
	F->ccaes_cbc_encrypt->cbc(ctx, &iv, 1, buf, buf);
	F->ccaes_cbc_encrypt->cbc(ctx, &iv, 3, buf + 16, buf + 16);
	expect("aes-cbc encrypt", buf, ct_hex);
	unhex("000102030405060708090a0b0c0d0e0f", iv.b);
	F->ccaes_cbc_decrypt->init(F->ccaes_cbc_decrypt, ctx, key_len, key);
	F->ccaes_cbc_decrypt->cbc(ctx, &iv, 3, buf, buf);
	F->ccaes_cbc_decrypt->cbc(ctx, &iv, 1, buf + 48, buf + 48);
	expect("aes-cbc decrypt", buf, SP800_PT);
	free(ctx);
}

static void
check_ctr(const char *key_hex, const char *ct_hex)
{
	uint8_t key[32], iv[16], buf[64];
	size_t key_len = unhex(key_hex, key);
	ccctr_ctx *ctx = aligned_alloc(16, 512);

	unhex("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff", iv);
	unhex(SP800_PT, buf);
	F->ccaes_ctr_crypt->init(F->ccaes_ctr_crypt, ctx, key_len, key, iv);
	F->ccaes_ctr_crypt->ctr(ctx, 5, buf, buf);
	F->ccaes_ctr_crypt->ctr(ctx, 30, buf + 5, buf + 5);
	F->ccaes_ctr_crypt->ctr(ctx, 29, buf + 35, buf + 35);
	expect("aes-ctr", buf, ct_hex);
	F->ccaes_ctr_crypt->setctr(F->ccaes_ctr_crypt, ctx, iv);
	F->ccaes_ctr_crypt->ctr(ctx, 64, buf, buf);
	expect("aes-ctr back", buf, SP800_PT);
	free(ctx);
}

static void
check_xts(const char *key1_hex, const char *key2_hex, const char *iv_hex,
    const uint8_t *pt, size_t len, const char *ct_hex)
{
	uint8_t key1[32], key2[32], iv[16];
	uint8_t *buf = malloc(len);
	size_t key_len = unhex(key1_hex, key1);
	ccxts_ctx *ctx = aligned_alloc(16, 1024);
	ccxts_tweak tweak;

	unhex(key2_hex, key2);
	unhex(iv_hex, iv);
	F->ccaes_xts_encrypt->init(F->ccaes_xts_encrypt, ctx, key_len, key1, key2);
	F->ccaes_xts_encrypt->set_tweak(ctx, &tweak, iv);
	F->ccaes_xts_encrypt->xts(ctx, &tweak, 1, pt, buf);
	F->ccaes_xts_encrypt->xts(ctx, &tweak, len / 16 - 1, pt + 16, buf + 16);
	expect("aes-xts encrypt", buf, ct_hex);
	F->ccaes_xts_decrypt->init(F->ccaes_xts_decrypt, ctx, key_len, key1, key2);
	F->ccaes_xts_decrypt->set_tweak(ctx, &tweak, iv);
	F->ccaes_xts_decrypt->xts(ctx, &tweak, len / 16, buf, buf);
	report("aes-xts decrypt", memcmp(buf, pt, len) == 0);
	free(buf);
	free(ctx);
}

static void
test_aes(void)
{
	const char *k128 = "2b7e151628aed2a6abf7158809cf4f3c";
	const char *k192 = "8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b";
	const char *k256 = "603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4";
	uint8_t data[512];

	check_ecb("000102030405060708090a0b0c0d0e0f", "69c4e0d86a7b0430d8cdb78070b4c55a");
	check_ecb("000102030405060708090a0b0c0d0e0f1011121314151617", "dda97ca4864cdfe06eaf70a0ec0d7191");
	check_ecb("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f",
	    "8ea2b7ca516745bfeafc49904b496089");

	check_cbc(k128, "7649abac8119b246cee98e9b12e9197d5086cb9b507219ee95db113a917678b2"
	    "73bed6b8e3c1743b7116e69e222295163ff1caa1681fac09120eca307586e1a7");
	check_cbc(k192, "4f021db243bc633d7178183a9fa071e8b4d9ada9ad7dedf4e5e738763f69145a"
	    "571b242012fb7ae07fa9baac3df102e008b0e27988598881d920a9e64f5615cd");
	check_cbc(k256, "f58c4c04d6e5f1ba779eabfb5f7bfbd69cfc4e967edb808d679f777bc6702c7d"
	    "39f23369a9d9bacfa530e26304231461b2eb05e2c39be9fcda6c19078c6a9d1b");
	check_ctr(k128, "874d6191b620e3261bef6864990db6ce9806f66b7970fdff8617187bb9fffdff"
	    "5ae4df3edbd5d35e5b4f09020db03eab1e031dda2fbe03d1792170a0f3009cee");
	check_ctr(k192, "1abc932417521ca24f2b0459fe7e6e0b090339ec0aa6faefd5ccc2c6f4ce8e94"
	    "1e36b26bd1ebc670d1bd1d665620abf74f78a7f6d29809585a97daec58c6b050");
	check_ctr(k256, "601ec313775789a5b7a7f504bbf3d228f443e3ca4d62b59aca84e990cacaf5c5"
	    "2b0930daa23de94ce87017ba2d84988ddfc9c58db67aada613c2dd08457941a6");

	memset(data, 0, sizeof(data));
	check_xts(repeat("00", 16), repeat("00", 16), repeat("00", 16), data, 32,
	    "917cf69ebd68b2ec9b9fe9a3eadda692cd43d2f59598ed858c02c2652fbf922e");
	memset(data, 0x44, sizeof(data));
	check_xts(repeat("11", 16), repeat("22", 16), "33333333330000000000000000000000", data, 32,
	    "c454185e6a16936e39334038acef838bfb186fff7480adc4289382ecd6d394f0");
	for (unsigned i = 0; i < 512; i++) {
		data[i] = (uint8_t)i;
	}
	check_xts("27182818284590452353602874713526", "31415926535897932384626433832795",
	    repeat("00", 16), data, 512,
	    "27a7479befa1d476489f308cd4cfa6e2a96e4bbe3208ff25287dd3819616e89c");
	check_xts("2718281828459045235360287471352662497757247093699959574966967627",
	    "3141592653589793238462643383279502884197169399375105820974944592",
	    "ff000000000000000000000000000000", data, 512,
	    "1c3b3a102f770386e4836c99e370cf9bea00803f5e482357a4ae12d414a3e63b");

	report("CBC context fits", F->ccaes_cbc_encrypt->size <= sizeof(aes_encrypt_ctx) &&
	    F->ccaes_cbc_decrypt->size <= sizeof(aes_decrypt_ctx));
	report("XTS context fits", F->ccaes_xts_encrypt->size <= sizeof(((symmetric_xts *)0)->enc) &&
	    F->ccaes_xts_decrypt->size <= sizeof(((symmetric_xts *)0)->dec));
}

static void
check_cts(const char *pt_hex, const char *ct_hex)
{
	uint8_t key[16], buf[64];
	size_t len = unhex(pt_hex, buf);
	cccbc_ctx *ctx = aligned_alloc(16, 512);
	cccbc_iv iv;

	unhex("636869636b656e207465726979616b69", key);
	memset(&iv, 0, sizeof(iv));
	F->ccaes_cbc_encrypt->init(F->ccaes_cbc_encrypt, ctx, 16, key);
	F->ccpad_cts3_encrypt_fn(F->ccaes_cbc_encrypt, ctx, &iv, len, buf, buf);
	expect("aes-cts encrypt", buf, ct_hex);
	memset(&iv, 0, sizeof(iv));
	F->ccaes_cbc_decrypt->init(F->ccaes_cbc_decrypt, ctx, 16, key);
	F->ccpad_cts3_decrypt_fn(F->ccaes_cbc_decrypt, ctx, &iv, len, buf, buf);
	expect("aes-cts decrypt", buf, pt_hex);
	free(ctx);
}

static void
check_gcm(const char *key_hex, const char *iv_hex, const char *aad_hex,
    const char *pt_hex, const char *ct_hex, const char *tag_hex)
{
	uint8_t key[32], iv[128], aad[64], buf[80], tag[16];
	size_t key_len = unhex(key_hex, key), iv_len = unhex(iv_hex, iv);
	size_t aad_len = unhex(aad_hex, aad), len = unhex(pt_hex, buf);
	size_t split = len / 3, aad_split = aad_len / 3;
	const struct ccmode_gcm *enc = F->ccaes_gcm_encrypt, *dec = F->ccaes_gcm_decrypt;
	ccgcm_ctx *ctx = aligned_alloc(16, 1024);

	enc->init(enc, ctx, key_len, key);
	for (unsigned pass = 0; pass < 2; pass++) {
		unhex(pt_hex, buf);
		report("gcm set_iv", enc->set_iv(ctx, iv_len, iv) == 0);
		enc->gmac(ctx, aad_split, aad);
		enc->gmac(ctx, aad_len - aad_split, aad + aad_split);
		enc->gcm(ctx, split, buf, buf);
		enc->gcm(ctx, len - split, buf + split, buf + split);
		report("gcm finalize", enc->finalize(ctx, 16, tag) == 0);
		expect("gcm ciphertext", buf, ct_hex);
		expect("gcm tag", tag, tag_hex);
		enc->reset(ctx);
	}
	dec->init(dec, ctx, key_len, key);
	dec->set_iv(ctx, iv_len, iv);
	dec->gmac(ctx, aad_len, aad);
	dec->gcm(ctx, len, buf, buf);
	report("gcm verify", dec->finalize(ctx, 16, tag) == 0);
	expect("gcm plaintext", buf, pt_hex);
	dec->reset(ctx);
	dec->set_iv(ctx, iv_len, iv);
	dec->gmac(ctx, aad_len, aad);
	dec->gcm(ctx, len, buf, buf);
	tag[3] ^= 1;
	report("gcm rejects bad data", dec->finalize(ctx, 16, tag) != 0);

	if (iv_len == 12) {
		uint8_t next[12], again[80];

		F->ccgcm_init_with_iv_fn(enc, ctx, key_len, key, iv);
		report("gcm refuses set_iv", enc->reset(ctx) == 0 && enc->set_iv(ctx, 12, iv) != 0);
		report("gcm inc_iv", F->ccgcm_inc_iv_fn(enc, ctx, next) == 0 &&
		    next[11] == (uint8_t)(iv[11] + 1) && memcmp(next, iv, 10) == 0);
		unhex(pt_hex, buf);
		enc->gcm(ctx, len, buf, buf);
		enc->finalize(ctx, 16, tag);
		dec->init(dec, ctx, key_len, key);
		dec->set_iv(ctx, 12, next);
		dec->gcm(ctx, len, buf, again);
		report("gcm inc_iv round trip", dec->finalize(ctx, 16, tag) == 0);
	}
	free(ctx);
}

static void
test_modes(void)
{
	const char *key = "feffe9928665731c6d6a8f9467308308";
	const char *key256 = "feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308";
	const char *aad = "feedfacedeadbeeffeedfacedeadbeefabaddad2";
	const char *pt64 = "d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a72"
	    "1c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b391aafd255";
	const char *pt60 = "d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a72"
	    "1c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39";
	const char *liked = "4920776f756c64206c696b65207468652047656e6572616c20476175277320436869636b656e"
	    "2c20706c656173652c20616e6420776f6e746f6e20736f75702e";
	char part[80];

	snprintf(part, sizeof(part), "%.34s", liked);
	check_cts(part, "c6353568f2bf8cb4d8a580362da7ff7f97");
	snprintf(part, sizeof(part), "%.62s", liked);
	check_cts(part, "fc00783e0efdb2c1d445d4c8eff7ed2297687268d6ecccc0c07b25e25ecfe5");
	snprintf(part, sizeof(part), "%.64s", liked);
	check_cts(part, "39312523a78662d5be7fcbcc98ebf5a897687268d6ecccc0c07b25e25ecfe584");

	check_gcm(repeat("00", 16), repeat("00", 12), "", "", "", "58e2fccefa7e3061367f1d57a4e7455a");
	check_gcm(repeat("00", 16), repeat("00", 12), "", repeat("00", 16),
	    "0388dace60b6a392f328c2b971b2fe78", "ab6e47d42cec13bdf53a67b21257bddf");
	check_gcm(key, "cafebabefacedbaddecaf888", "", pt64,
	    "42831ec2217774244b7221b784d0d49ce3aa212f2c02a4e035c17e2329aca12e"
	    "21d514b25466931c7d8f6a5aac84aa051ba30b396a0aac973d58e091473f5985",
	    "4d5c2af327cd64a62cf35abd2ba6fab4");
	check_gcm(key, "cafebabefacedbaddecaf888", aad, pt60,
	    "42831ec2217774244b7221b784d0d49ce3aa212f2c02a4e035c17e2329aca12e"
	    "21d514b25466931c7d8f6a5aac84aa051ba30b396a0aac973d58e091",
	    "5bc94fbc3221a5db94fae95ae7121a47");
	check_gcm(key, "cafebabefacedbad", aad, pt60,
	    "61353b4c2806934a777ff51fa22a4755699b2a714fcdc6f83766e5f97b6c7423"
	    "73806900e49f24b22b097544d4896b424989b5e1ebac0f07c23f4598",
	    "3612d2e79e3b0785561be14aaca2fccb");
	check_gcm(key256, "cafebabefacedbaddecaf888", aad, pt60,
	    "522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa"
	    "8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662",
	    "76fc6ece0f4e1768cddf8853bb2d551b");
}

static void
test_chacha(void)
{
	static const char text[] = "Ladies and Gentlemen of the class of '99: If I could offer you "
	    "only one tip for the future, sunscreen would be it.";
	const char *ct = "d31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d6"
	    "3dbea45e8ca9671282fafb69da92728b1a71de0a9e060b2905d6a5b67ecd3b36"
	    "92ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7bc"
	    "3ff4def08e4b7a9de576d26586cec64b6116";
	ccchacha20poly1305_fns_t fns = F->ccchacha20poly1305_fns;
	const struct ccchacha20poly1305_info *info = fns->info();
	const size_t len = sizeof(text) - 1;
	ccchacha20poly1305_ctx ctx;
	uint8_t key[32], nonce[12], aad[12], buf[128], block[64], tag[16];

	unhex("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f", key);
	unhex("000000090000004a00000000", nonce);
	uvm_chacha20_block(key, 1, nonce, block);
	expect("chacha20 block", block, "10f1e7e4d13b5915500fdd1fa32071c4c7d1f4c733c068030422aa9ac3d46c4e"
	    "d2826446079faa0914c2d705d98b02a2b5129cd1de164eb9cbd083e8a2503c4e");

	unhex("808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f", key);
	unhex("070000004041424344454647", nonce);
	unhex("50515253c0c1c2c3c4c5c6c7", aad);
	fns->init(info, &ctx, key);
	report("chacha needs a nonce", fns->aad(info, &ctx, 1, aad) != 0);
	for (unsigned pass = 0; pass < 2; pass++) {
		fns->reset(info, &ctx);
		fns->setnonce(info, &ctx, nonce);
		fns->aad(info, &ctx, 5, aad);
		fns->aad(info, &ctx, 7, aad + 5);
		fns->encrypt(info, &ctx, 50, text, buf);
		fns->encrypt(info, &ctx, len - 50, text + 50, buf + 50);
		report("chacha finalize", fns->finalize(info, &ctx, tag) == 0);
		expect("chacha ciphertext", buf, ct);
		expect("chacha tag", tag, "1ae10b594f09e26a7e902ecbd0600691");
	}
	fns->reset(info, &ctx);
	fns->setnonce(info, &ctx, nonce);
	fns->aad(info, &ctx, 12, aad);
	fns->decrypt(info, &ctx, len, buf, buf);
	report("chacha verify", fns->verify(info, &ctx, tag) == 0);
	report("chacha plaintext", memcmp(buf, text, len) == 0);
	tag[0] ^= 1;
	fns->reset(info, &ctx);
	fns->setnonce(info, &ctx, nonce);
	report("chacha rejects bad tag", fns->verify(info, &ctx, tag) != 0);
}

static void
test_chacha_appendix(void)
{
	ccchacha20poly1305_fns_t fns = F->ccchacha20poly1305_fns;
	const struct ccchacha20poly1305_info *info = fns->info();
	ccchacha20poly1305_ctx ctx;
	uint8_t key[32], nonce[12], aad[12], tag[16], buf[265];
	size_t len = unhex("64a0861575861af460f062c79be643bd5e805cfd345cf389f108670ac76c8cb2"
	    "4c6cfc18755d43eea09ee94e382d26b0bdb7b73c321b0100d4f03b7f355894cf"
	    "332f830e710b97ce98c8a84abd0b948114ad176e008d33bd60f982b1ff37c855"
	    "9797a06ef4f0ef61c186324e2b3506383606907b6a7c02b0f9f6157b53c867e4"
	    "b9166c767b804d46a59b5216cde7a4e99040c5a40433225ee282a1b0a06c523e"
	    "af4534d7f83fa1155b0047718cbc546a0d072b04b3564eea1b422273f548271a"
	    "0bb2316053fa76991955ebd63159434ecebb4e466dae5a1073a6727627097a10"
	    "49e617d91d361094fa68f0ff77987130305beaba2eda04df997b714d6c6f2c29"
	    "a6ad5cb4022b02709b", buf);

	unhex("1c9240a5eb55d38af333888604f6b5f0473917c1402b80099dca5cbc207075c0", key);
	unhex("000000000102030405060708", nonce);
	unhex("f33388860000000000004e91", aad);
	unhex("eead9d67890cbb22392336fea1851f38", tag);
	fns->init(info, &ctx, key);
	fns->setnonce(info, &ctx, nonce);
	fns->aad(info, &ctx, 12, aad);
	fns->decrypt(info, &ctx, len, buf, buf);
	report("chacha A.5 verify", fns->verify(info, &ctx, tag) == 0);
	report("chacha A.5 plaintext", memcmp(buf, "Internet-Drafts are draft", 25) == 0);
}

static void
test_alg_interfaces(void)
{
	uint8_t out[64], ctx[512] __attribute__((aligned(16)));
	size_t size = F->digest_ctx_size_fn(CRYPTO_DIGEST_ALG_SHA256);

	F->digest_init_fn(CRYPTO_DIGEST_ALG_SHA256, ctx, size);
	F->digest_update_fn(CRYPTO_DIGEST_ALG_SHA256, ctx, size, "abc", 3);
	F->digest_final_fn(CRYPTO_DIGEST_ALG_SHA256, ctx, size, out, 32);
	expect("digest interface", out, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
	F->digest_fn(CRYPTO_DIGEST_ALG_SHA1, "abc", 3, out, 20);
	expect("digest one-shot interface", out, "a9993e364706816aba3e25717850c26c9cd0d89d");

	size = F->hmac_ctx_size_fn(CRYPTO_DIGEST_ALG_MD5);
	F->hmac_init_fn(CRYPTO_DIGEST_ALG_MD5, ctx, size, "Jefe", 4);
	F->hmac_update_fn(CRYPTO_DIGEST_ALG_MD5, ctx, size, "what do ya want for nothing?", 28);
	F->hmac_final_generate_fn(CRYPTO_DIGEST_ALG_MD5, ctx, size, out, 16);
	expect("hmac interface", out, "750c783e6ab0b503eaa86e310a5db738");
	report("hmac verify interface", F->hmac_verify_fn(CRYPTO_DIGEST_ALG_MD5, "Jefe", 4,
	    "what do ya want for nothing?", 28, out, 16));
	out[0] ^= 1;
	report("hmac verify rejects", !F->hmac_verify_fn(CRYPTO_DIGEST_ALG_MD5, "Jefe", 4,
	    "what do ya want for nothing?", 28, out, 16));
}

static bool
looks_random(const uint8_t *p, size_t len)
{
	size_t ones = 0;

	for (size_t i = 0; i < len; i++) {
		ones += (size_t)__builtin_popcount(p[i]);
	}
	return ones > len * 4 - len / 4 && ones < len * 4 + len / 4;
}

static void
test_random(void)
{
	uint8_t a[4096], b[4096];
	uint64_t ctx[CRYPTO_RANDOM_MAX_CTX_SIZE / 8], v;
	unsigned histogram[10] = { 0 };
	bool in_range = true;
	int error = 1;
	struct ccrng_state *rng = F->ccrng_fn(&error);

	report("ccrng", rng != NULL && error == 0 && ccrng_generate(rng, sizeof(a), a) == 0);
	ccrng_generate(rng, sizeof(b), b);
	report("ccrng output differs", memcmp(a, b, sizeof(a)) != 0);
	report("ccrng output is balanced", looks_random(a, sizeof(a)) && looks_random(b, sizeof(b)));

	for (current_cpu = 1; current_cpu < MAX_CPUS; current_cpu++) {
		prng_funcs.initgen(prng_ctx, current_cpu);
		read_frandom(b, 32);
		report("per-CPU generators differ", memcmp(a, b, 32) != 0);
		memcpy(a, b, 32);
	}
	current_cpu = 0;
	prng_funcs.reseed(prng_ctx, 5, "hello");
	for (unsigned i = 0; i < 2000000000u && entropy_calls == 0; i++) {
		prng_funcs.refresh(prng_ctx);
	}
	report("refresh pulls entropy", entropy_calls == 1);
	read_frandom(b, 7);
	report("interrupt state restored", interrupts == TRUE);

	report("kmem context size", F->random_kmem_ctx_size_fn() <= sizeof(ctx));
	F->random_kmem_init_fn(ctx);
	for (unsigned i = 0; i < 100000; i++) {
		F->random_uniform_fn(ctx, 10, &v);
		in_range = in_range && v < 10;
		histogram[v % 10]++;
	}
	report("uniform stays in range", in_range);
	for (unsigned i = 0; i < 10; i++) {
		report("uniform is flat", histogram[i] > 9500 && histogram[i] < 10500);
	}
	F->random_uniform_fn(ctx, 1, &v);
	report("uniform with bound 1", v == 0);
	F->random_generate_fn(ctx, a, sizeof(a));
	report("kmem output is balanced", looks_random(a, sizeof(a)));
}

static void
test_table(void)
{
	void *const *entries = (void *const *)F;
	uint8_t key[8] = { 0x00, 0x01, 0x02, 0x03, 0xfe, 0xff, 0x80, 0x7f };

	for (size_t i = 0; i < sizeof(*F) / sizeof(void *); i++) {
		report("table entry is set", entries[i] != NULL);
	}
	F->ccdes_key_set_odd_parity_fn(key, sizeof(key));
	expect("des parity", key, "01010202fefe807f");
}

int
main(void)
{
	uvm_crypto_register();
	uvm_prng_register();
	test_table();
	test_digests();
	test_hmac();
	test_aes();
	test_modes();
	test_chacha();
	test_chacha_appendix();
	test_alg_interfaces();
	test_random();
	printf("shims alone: %u checks, %u failures\n", checks, failures);
	return failures != 0;
}
