/* ccdigest.h: hash functions: the descriptor, the running context and its accessors. */
#ifndef UVM_CCDIGEST_H
#define UVM_CCDIGEST_H

#include <corecrypto/cc.h>
#include <corecrypto/ccn.h>

typedef struct ccdigest_state {
	uint8_t state[1];
} CC_ALIGNED(8) *ccdigest_state_t;

typedef struct ccdigest_ctx {
	uint8_t state[1];
} CC_ALIGNED(8) *ccdigest_ctx_t;

typedef const unsigned char *ccoid_t;

struct ccdigest_info {
	size_t output_size;
	size_t state_size;
	size_t block_size;
	size_t oid_size;
	ccoid_t oid;
	const void *initial_state;
	void (*compress)(ccdigest_state_t st, size_t nblocks, const void *blocks);
	void (*final)(const struct ccdigest_info *di, ccdigest_ctx_t dc, unsigned char *out);
	cc_impl_t impl;
};

typedef const struct ccdigest_info *uvm_digest_getter(void);

#define MAX_DIGEST_OUTPUT_SIZE 64

/* DER object identifiers: RFC 8017, appendix B.1. */
#define CC_DIGEST_OID_MD5 ((ccoid_t)"\x06\x08\x2a\x86\x48\x86\xf7\x0d\x02\x05")
#define CC_DIGEST_OID_SHA1 ((ccoid_t)"\x06\x05\x2b\x0e\x03\x02\x1a")
#define CC_DIGEST_OID_SHA256 ((ccoid_t)"\x06\x09\x60\x86\x48\x01\x65\x03\x04\x02\x01")
#define CC_DIGEST_OID_SHA384 ((ccoid_t)"\x06\x09\x60\x86\x48\x01\x65\x03\x04\x02\x02")
#define CC_DIGEST_OID_SHA512 ((ccoid_t)"\x06\x09\x60\x86\x48\x01\x65\x03\x04\x02\x03")

/*
 * A context holds, in this order: the count of hashed bits (64-bit), the
 * chaining state, one block of pending input, and the number of bytes pending
 * (32-bit).
 */
#define UVM_DIGEST_HEAD sizeof(uint64_t)
#define ccdigest_ctx_size(state_nbytes, block_nbytes) \
	((state_nbytes) + UVM_DIGEST_HEAD + (block_nbytes) + sizeof(unsigned int))
#define ccdigest_di_size(di) ccdigest_ctx_size((di)->state_size, (di)->block_size)

#define ccdigest_ctx_decl(state_nbytes, block_nbytes, name) \
	cc_ctx_decl(struct ccdigest_ctx, ccdigest_ctx_size(state_nbytes, block_nbytes), name)
#define ccdigest_di_decl(di, name) cc_ctx_decl(struct ccdigest_ctx, ccdigest_di_size(di), name)
#define ccdigest_di_clear(di, name) cc_clear(ccdigest_di_size(di), name)

#define ccdigest_nbits(di, dc) (*(uint64_t *)(void *)(dc)->state)
#define ccdigest_state(di, dc) ((ccdigest_state_t)(void *)((dc)->state + UVM_DIGEST_HEAD))
#define ccdigest_data(di, dc) ((dc)->state + (di)->state_size + UVM_DIGEST_HEAD)
#define ccdigest_num(di, dc) (*(unsigned int *)(void *)(ccdigest_data(di, dc) + (di)->block_size))

#define ccdigest_u32(st) ((uint32_t *)(void *)(st)->state)
#define ccdigest_u64(st) ((uint64_t *)(void *)(st)->state)
#define ccdigest_state_u32(di, dc) ccdigest_u32(ccdigest_state(di, dc))
#define ccdigest_state_ccn(di, dc) ((cc_unit *)ccdigest_state(di, dc))

#ifdef __cplusplus
extern "C" {
#endif

void ccdigest_init(const struct ccdigest_info *di, ccdigest_ctx_t dc);
void ccdigest_update(const struct ccdigest_info *di, ccdigest_ctx_t dc, size_t nbytes, const void *in);

CC_INLINE void
ccdigest_final(const struct ccdigest_info *di, ccdigest_ctx_t dc, unsigned char *out)
{
	di->final(di, dc, out);
}

#ifdef __cplusplus
}
#endif

#endif
