/* macros.c: one function per function-like macro of the interface; check.py compares the generated code. */
#include <corecrypto/ccaes.h>
#include <corecrypto/cchkdf.h>
#include <corecrypto/cchmac.h>
#include <corecrypto/ccrng.h>
#include <corecrypto/ccrsa.h>
#include <corecrypto/ccsha2.h>
#include "ccmode_internal.h"
#include "ccdigest_internal.h"

#define DI const struct ccdigest_info *di
#define DIFF(p, c) ((size_t)((char *)(p) - (char *)(c)))

size_t digest_size(DI) { return ccdigest_di_size(di); }
size_t digest_state(DI, ccdigest_ctx_t c) { return DIFF(ccdigest_state(di, c), c); }
size_t digest_state32(DI, ccdigest_ctx_t c) { return DIFF(ccdigest_state_u32(di, c), c); }
size_t digest_state_ccn(DI, ccdigest_ctx_t c) { return DIFF(ccdigest_state_ccn(di, c), c); }
size_t digest_nbits(DI, ccdigest_ctx_t c) { return DIFF(&ccdigest_nbits(di, c), c); }
size_t digest_data(DI, ccdigest_ctx_t c) { return DIFF(ccdigest_data(di, c), c); }
size_t digest_num(DI, ccdigest_ctx_t c) { return DIFF(&ccdigest_num(di, c), c); }
size_t hmac_size(DI) { return cchmac_di_size(di); }
size_t hmac_digest(DI, cchmac_ctx_t c) { return DIFF(cchmac_digest_ctx(di, c), c); }
size_t hmac_ostate(DI, cchmac_ctx_t c) { return DIFF(cchmac_ostate(di, c), c); }
size_t hmac_ostate32(DI, cchmac_ctx_t c) { return DIFF(cchmac_ostate32(di, c), c); }
size_t hmac_istate(DI, cchmac_ctx_t c) { return DIFF(cchmac_istate(di, c), c); }
size_t hmac_istate32(DI, cchmac_ctx_t c) { return DIFF(cchmac_istate32(di, c), c); }
size_t hmac_num(DI, cchmac_ctx_t c) { return DIFF(&cchmac_num(di, c), c); }
size_t hmac_nbits(DI, cchmac_ctx_t c) { return DIFF(&cchmac_nbits(di, c), c); }
size_t hmac_data(DI, cchmac_ctx_t c) { return DIFF(cchmac_data(di, c), c); }

size_t size_digest(size_t n, size_t m) { return ccdigest_ctx_size(n, m); }
size_t size_hmac(size_t n, size_t m) { return cchmac_ctx_size(n, m); }
size_t size_ctx(size_t n) { return cc_ctx_sizeof(ccgcm_ctx, n); }
size_t size_size(size_t n) { return ccn_sizeof_size(n); }
size_t size_nof_size(size_t n) { return ccn_nof_size(n); }
size_t size_n(size_t n) { return ccn_sizeof_n(n); }
size_t size_bits(size_t n) { return ccn_sizeof(n); }
size_t size_nof(size_t n) { return ccn_nof(n); }
size_t ceiling(size_t a, size_t b) { return cc_ceiling(a, b); }
size_t ceiling4(size_t a) { return cc_ceiling(a, (size_t)4); }
size_t min(size_t a, size_t b) { return CC_MIN(a, b); }
size_t max_eval(size_t a, size_t b) { return CC_MAX_EVAL(a, b); }

#define TYPE(x) _Generic((x), uint8_t *: 1, uint32_t *: 2, uint64_t *: 3, uint64_t: 4, uint32_t: 5, \
	ccdigest_state_t: 6, ccdigest_ctx_t: 7, size_t: 8, void *: 9, ccecb_ctx *: 10, \
	const struct ccmode_ecb *: 11, default: 99)
void
types(DI, ccdigest_ctx_t c, cchmac_ctx_t h, size_t n, struct ccrsa_pub_ctx *k, ccgcm_ctx *g, int *o)
{
	*o++ = TYPE(ccdigest_state(di, c)); *o++ = TYPE(ccdigest_nbits(di, c)); *o++ = TYPE(ccdigest_data(di, c));
	*o++ = TYPE(ccdigest_num(di, c)); *o++ = TYPE(ccdigest_state_ccn(di, c)); *o++ = TYPE(ccdigest_state_u32(di, c));
	*o++ = TYPE(ccdigest_u32(ccdigest_state(di, c))); *o++ = TYPE(ccdigest_u64(ccdigest_state(di, c)));
	*o++ = TYPE(cchmac_digest_ctx(di, h)); *o++ = TYPE(cchmac_ostate(di, h)); *o++ = TYPE(cchmac_istate(di, h));
	*o++ = TYPE(cchmac_istate32(di, h)); *o++ = TYPE(cchmac_ostate32(di, h)); *o++ = TYPE(cchmac_num(di, h));
	*o++ = TYPE(cchmac_nbits(di, h)); *o++ = TYPE(cchmac_data(di, h)); *o++ = TYPE(ccdigest_di_size(di));
	*o++ = TYPE(cchmac_di_size(di)); *o++ = TYPE(cc_ctx_sizeof(ccgcm_ctx, n)); *o++ = TYPE(ccn_nof(n));
	*o++ = TYPE(cc_ceiling(n, n)); *o++ = TYPE(ccrsa_ctx_n(k)); *o++ = TYPE(cc_load32_be((uint8_t *)o)); *o++ = TYPE(cc_load64_be((uint8_t *)o));
	*o++ = TYPE(cc_load_le((uint8_t *)o)); *o++ = TYPE(CCMODE_GCM_KEY_ECB_KEY(g)); *o++ = TYPE(CCMODE_GCM_KEY_ECB(g));
	*o++ = TYPE(CCMODE_GCM_KEY_PAD(g)); *o++ = TYPE(CCMODE_GCM_KEY_H(g));
}

/* Size, element size and offset of an array that is a structure member. */
#define MEMBER(n, decl) struct member_##n { char c; decl; }; const size_t in_struct_##n[] = { \
	sizeof(((struct member_##n *)0)->m), sizeof(((struct member_##n *)0)->m[0]), \
	__builtin_offsetof(struct member_##n, m) }
MEMBER(1, ccgcm_ctx_decl(1, m));
MEMBER(2, ccgcm_ctx_decl(17, m));
MEMBER(3, cccbc_iv_decl(16, m));
MEMBER(4, cccbc_ctx_decl(33, m));
MEMBER(5, ccxts_ctx_decl(160, m));
MEMBER(6, ccxts_tweak_decl(24, m));
MEMBER(7, ccecb_ctx_decl(240, m));
MEMBER(8, ccrsa_pub_ctx_decl(512, m));
MEMBER(9, ccrsa_pub_ctx_decl(520, m));
MEMBER(10, ccrsa_pub_ctx_decl(8, m));
MEMBER(11, ccdigest_ctx_decl(16, 64, m));
MEMBER(12, ccdigest_ctx_decl(20, 64, m));
MEMBER(13, ccdigest_ctx_decl(32, 64, m));
MEMBER(14, ccdigest_ctx_decl(64, 128, m));
MEMBER(15, cchmac_ctx_decl(16, 64, m));
MEMBER(16, cchmac_ctx_decl(20, 64, m));
MEMBER(17, cchmac_ctx_decl(32, 64, m));
MEMBER(18, cchmac_ctx_decl(64, 128, m));

extern void use(void *);
void local_gcm(size_t n) { ccgcm_ctx_decl(n, x); use(x); ccgcm_ctx_clear(n, x); }
void local_cbc(size_t n) { cccbc_ctx_decl(n, x); use(x); cccbc_ctx_clear(n, x); }
void local_iv(size_t n) { cccbc_iv_decl(n, x); use(x); }
void local_tweak(size_t n) { ccxts_tweak_decl(n, x); use(x); }
void local_digest(DI) { ccdigest_di_decl(di, x); use(x); ccdigest_di_clear(di, x); }
void local_hmac(DI) { cchmac_di_decl(di, x); use(x); cchmac_di_clear(di, x); }

void copy_state(DI, void *a, void *b) { ccdigest_copy_state(di, a, b); }
void final(DI, ccdigest_ctx_t c, unsigned char *out) { ccdigest_final(di, c, out); }
int generate(struct ccrng_state *r, size_t n, void *out) { return ccrng_generate(r, n, out); }
bool same_oid(ccoid_t a, ccoid_t b) { return ccoid_equal(a, b); }
void *copy(void *a, void *b, size_t n) { return cc_memcpy(a, b, n); }
void *fill(void *a, int b, size_t n) { return cc_memset(a, b, n); }
void copy_known(void *b, size_t n) { char x[32]; cc_memcpy(x, b, n); use(x); }
void fill_known(int b, size_t n) { char x[32]; cc_memset(x, b, n); use(x); }
cc_unit load_le(uint8_t *a) { return cc_load_le(a); }
void store_le(uint8_t *a, cc_unit v) { cc_store_le(v, a); }
void zero(cc_unit *a, cc_size n) { ccn_zero(n, a); }
int asserting(int a) { cc_assert(a); return a; }
void stop(void) { cc_abort("a"); use(0); }
int hint(int a) { if (CC_UNLIKELY(a)) { use(0); } return 0; }
size_t gcm_key(ccgcm_ctx *g) { return DIFF(CCMODE_GCM_KEY_Y_0(g), g) + DIFF(CCMODE_GCM_KEY_PAD(g), g) * 1000 + DIFF(CCMODE_GCM_KEY_X(g), g) * 1000000; }

const ccoid_t oids[] = { CC_DIGEST_OID_MD5, CC_DIGEST_OID_SHA1, CC_DIGEST_OID_SHA256, CC_DIGEST_OID_SHA384, CC_DIGEST_OID_SHA512 };
