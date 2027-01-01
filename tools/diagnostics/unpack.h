/*
 * The packing that the UEFI specification calls "EFI Compression Algorithm" (POSITIONS 4) and EDK's own variant of it with a larger window (POSITIONS 5), which Apple uses: LZ77 with three sets of Huffman
 * codes for each block. Written from the specification's chapter on it.
 */
#include <stdint.h>

struct codes {
	uint8_t length[512];
	uint16_t symbol[512];
	int first[18], begin[18], count[18], only;
};

struct unpacking {
	const uint8_t *in;
	uint32_t size, at, bits;
	int have, bad;
	struct codes more, letters, places;
};

static uint32_t
bits(struct unpacking *u, int n)
{
	uint32_t v = 0;
	while (n--) {
		if (!u->have) {
			if (u->at >= u->size + 8)
				u->bad = 1;
			u->bits = u->at < u->size ? u->in[u->at] : 0, u->at++, u->have = 8;
		}
		v = v << 1 | (u->bits >> --u->have & 1);
	}
	return (v);
}

static void
ordered(struct codes *c, int n)
{
	int code = 0, at = 0;
	c->only = -1;
	for (int l = 1; l <= 16; l++) {
		code <<= 1, c->first[l] = code, c->begin[l] = at;
		for (int i = 0; i < n; i++)
			if (c->length[i] == l)
				c->symbol[at++] = i;
		c->count[l] = at - c->begin[l], code += c->count[l];
	}
}

static int
decoded(struct unpacking *u, struct codes *c)
{
	if (c->only >= 0)
		return (c->only);
	for (int l = 1, v = 0; l <= 16; l++) {
		v = v << 1 | bits(u, 1);
		if (v - c->first[l] < c->count[l])
			return (c->symbol[c->begin[l] + v - c->first[l]]);
	}
	u->bad = 1;
	return (0);
}

static void
lengths(struct unpacking *u, struct codes *c, int most, int wide, int gap)
{
	int n = bits(u, wide), i = 0;
	for (int k = 0; k < 512; k++)
		c->length[k] = 0;
	if (!n) {
		c->only = bits(u, wide);
		return;
	}
	while (i < n && i < most && !u->bad) {
		int l = bits(u, 3);
		if (l == 7)
			while (!u->bad && bits(u, 1))
				l++;
		c->length[i++] = l;
		if (i == gap)
			i += bits(u, 2);
	}
	ordered(c, most);
}

/* Says 0 when OUT has the SIZE bytes that the packed data says it has. */
static int
unpack(struct unpacking *u, const uint8_t *in, uint32_t in_size, uint8_t *out, uint32_t size, int positions)
{
	uint32_t at = 0, block = 0;
	u->in = in + 8, u->size = in_size - 8, u->at = 0, u->have = 0, u->bad = 0;
	while (at < size && !u->bad) {
		if (!block--) {
			block = (bits(u, 16) - 1) & 0xffff;
			lengths(u, &u->more, 19, 5, 3);
			int n = bits(u, 9), i = 0;
			for (int k = 0; k < 512; k++)
				u->letters.length[k] = 0;
			if (!n)
				u->letters.only = bits(u, 9);
			else {
				while (i < n && i < 510 && !u->bad) {
					int s = decoded(u, &u->more);
					if (s > 2)
						u->letters.length[i++] = s - 2;
					else
						i += s == 0 ? 1 : s == 1 ? bits(u, 4) + 3 : bits(u, 9) + 20;
				}
				ordered(&u->letters, 510);
			}
			lengths(u, &u->places, positions == 4 ? 14 : 20, positions, -1);
		}
		int s = decoded(u, &u->letters);
		if (s < 256) {
			out[at++] = s;
			continue;
		}
		uint32_t back = decoded(u, &u->places);
		if (back > 1)
			back = (1u << (back - 1)) + bits(u, back - 1);
		if (back >= at)
			return (1);
		for (int n = s - 253; n-- && at < size; at++)
			out[at] = out[at - back - 1];
	}
	return (u->bad);
}
