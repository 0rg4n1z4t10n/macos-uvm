/* unpack IN OUT: unpack.h as a program. Says which of the two variants it was. */
#include <stdio.h>
#include <stdlib.h>
#include "unpack.h"

int
main(int argc, char **argv)
{
	static uint8_t in[1 << 24];
	FILE *f = argc > 2 ? fopen(argv[1], "rb") : NULL;
	size_t n = f ? fread(in, 1, sizeof in, f) : 0;
	uint32_t size = n > 8 ? in[4] | in[5] << 8 | in[6] << 16 | (uint32_t)in[7] << 24 : 0;
	uint8_t *out = size && size < 1 << 28 ? malloc(size) : NULL;
	struct unpacking *u = malloc(sizeof *u);
	for (int p = 5; out && p >= 4; p--) {
		int bad = unpack(u, in, n, out, size, p);
		printf("variant %d: %s, %u of %zu bytes read\n", p, bad ? "no" : "yes", u->at + 8, n);
		if (!bad && u->at + 16 >= n) {
			fwrite(out, 1, size, fopen(argv[2], "wb"));
			return (0);
		}
	}
	return (1);
}
