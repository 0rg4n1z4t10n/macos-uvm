/* ccchacha20poly1305.h: ChaCha20-Poly1305 (RFC 8439). */
#ifndef UVM_CCCHACHA20POLY1305_H
#define UVM_CCCHACHA20POLY1305_H

#include <corecrypto/cc.h>

#define CCCHACHA20_KEY_NBYTES 32
#define CCCHACHA20POLY1305_NONCE_NBYTES 12
/* The 32-bit block counter starts at 1 for the text. */
#define CCCHACHA20POLY1305_TEXT_MAX_NBYTES ((1ULL << 38) - 64)

typedef struct {
	uint32_t state[16];
	uint8_t buffer[64];
	size_t leftover;
} ccchacha20_ctx;

/* 26-bit limbs: the key's r, 5 * r, and the accumulator. */
typedef struct {
	uint32_t r0, r1, r2, r3, r4;
	uint32_t s1, s2, s3, s4;
	uint32_t h0, h1, h2, h3, h4;
	uint8_t buf[16];
	size_t buf_used;
	uint8_t key[16];
} ccpoly1305_ctx;

#define CCCHACHA20POLY1305_STATE_SETNONCE 1
#define CCCHACHA20POLY1305_STATE_AAD 2
#define CCCHACHA20POLY1305_STATE_ENCRYPT 3
#define CCCHACHA20POLY1305_STATE_DECRYPT 4
#define CCCHACHA20POLY1305_STATE_FINAL 5

typedef struct {
	ccchacha20_ctx chacha20_ctx;
	ccpoly1305_ctx poly1305_ctx;
	uint64_t aad_nbytes;
	uint64_t text_nbytes;
	uint8_t state;
} ccchacha20poly1305_ctx;

struct ccchacha20poly1305_info {
};

#endif
