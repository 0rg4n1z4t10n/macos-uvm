/* An instruction whose end lies on a page that isn't there has to be a page fault at that page, whatever its first bytes say. Decodes random instructions whole and then cut at each byte. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "tr_internal.h"

bool tr_compat;
int tr_cpl = 3;
bool tr_has_tzcnt = true, tr_has_avx = true;

static u8 code[15];
static int there;

int
tr_fetch(u64 va, u8 *out, int n)
{
	int got = there < n ? there : n;

	(void)va;
	memcpy(out, code, (size_t)got);
	return (got);
}

int
main(int argc, char **argv)
{
	static const u8 first[] = { 0x66, 0xf2, 0xf3, 0x48, 0x0f, 0x0f, 0x0f, 0xc5, 0xc4, 0x67 };
	unsigned long whole = 0, wrong = 0;

	(void)argv;
	tr_compat = argc > 1;
	srandom(1);
	for (long round = 0; round < 6000000; round++) {
		int at = 0, map = (int)(random() % 4);
		Insn in, cut;

		for (int i = 0; i < 15; i++)
			code[i] = (u8)(random() >> 8);
		for (int n = (int)(random() % 4); at < n; at++)
			code[at] = first[random() % 10];
		if (map) {
			code[at++] = 0x0f;
			if (map > 1)
				code[at] = map == 2 ? 0x38 : 0x3a;
		}
		there = 15;
		x86_decode(0x1000, &in);
		if (in.op == OP_BAD || in.op == OP_UD)
			continue;
		whole++;
		for (there = 1; there < (int)(in.next - 0x1000); there++) {
			x86_decode(0x1000, &cut);
			if (cut.op == OP_BAD && cut.why != NULL && strcmp(cut.why, "FETCH_FAULT") == 0 && cut.target == 0x1000 + (u64)there)
				continue;
			if (wrong++ < 20) {
				printf("cut at %d of %d, %s:", there, (int)(in.next - 0x1000), cut.why ? cut.why : "taken as whole");
				for (int i = 0; i < (int)(in.next - 0x1000); i++)
					printf(" %02x", code[i]);
				printf("\n");
			}
		}
	}
	printf("%lu instructions, %lu wrong\n", whole, wrong);
	return (wrong != 0);
}
