/* ccchacha20poly1305.h: ChaCha20-Poly1305 (RFC 8439). */
#ifndef UVM_CCCHACHA20POLY1305_H
#define UVM_CCCHACHA20POLY1305_H

#include <corecrypto/cc.h>

#define CCCHACHA20_KEY_NBYTES 32
#define CCCHACHA20POLY1305_NONCE_NBYTES 12
/* The 32-bit block counter starts at 1 for the text. */
#define CCCHACHA20POLY1305_TEXT_MAX_NBYTES ((1ULL << 38) - 64)

/* .words: RFC 8439, section 2.3. The last .ready bytes of .stream aren't used yet. */
typedef struct {
	uint32_t words[16];
	uint8_t stream[64];
	size_t ready;
} ccchacha20_ctx;

/* Numbers of five 26-bit limbs, the lowest first: the key's r and the accumulator. .r5[i] is 5 * .r[i + 1]. */
typedef struct {
	uint32_t r[5], r5[4], acc[5];
	uint8_t pad[16];
	uint8_t pending[16];
	size_t npending;
} ccpoly1305_ctx;

typedef struct {
	ccchacha20_ctx cipher;
	ccpoly1305_ctx mac;
	/* Bytes of additional data and of text: what the tag covers at the end. */
	uint64_t length[2];
	/* What may come next (uvm_crypto.c). */
	uint8_t step;
} ccchacha20poly1305_ctx;

struct ccchacha20poly1305_info {
};

#endif
