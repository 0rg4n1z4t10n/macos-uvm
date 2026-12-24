#pragma once
/*
 * A fuzz input is a list of guest actions. Reads past its end give zeros, and
 * in_left() ends the loop.
 */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

struct in { const uint8_t *p, *end; };

static inline bool in_left(const struct in *in) { return (in->p < in->end); }

static inline uint8_t
in8(struct in *in)
{
	return (in->p < in->end ? *in->p++ : 0);
}

static inline uint16_t in16(struct in *in) { uint16_t l = in8(in); return ((uint16_t)(l | in8(in) << 8)); }
static inline uint32_t in32(struct in *in) { uint32_t l = in16(in); return (l | (uint32_t)in16(in) << 16); }
static inline uint64_t in64(struct in *in) { uint64_t l = in32(in); return (l | (uint64_t)in32(in) << 32); }

static inline void
in_bytes(struct in *in, void *buf, size_t len)
{
	size_t c = (size_t)(in->end - in->p) < len ? (size_t)(in->end - in->p) : len;

	memcpy(buf, in->p, c);
	memset((char *)buf + c, 0, len - c);
	in->p += c;
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size);
int LLVMFuzzerInitialize(int *argc, char ***argv);

/* The devices print what they reject; only a crash's own output is wanted. */
void fuzz_quiet(void);
