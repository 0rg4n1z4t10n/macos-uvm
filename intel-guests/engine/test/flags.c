/*
 * The functions of flags.py, which hand flags over jumps, calls, stores and new pages, four times over with other numbers. On an Intel Linux this prints what each
 * group of 64 gives, for flags-expected.h; as process 1 it compares.
 */
#ifdef __linux__
#include <stdint.h>
#include <stdio.h>
#define say_group(at, sum) printf("0x%llx,\n", (unsigned long long)(sum))
#else
#include "xnu.h"
static const uint64_t expected[] = {
#include "flags-expected.h"
};
static long wrong;
#define say_group(at, sum) (wrong += (sum) != expected[at])
#endif

enum { TURNS = 4, GROUP = 64 };
extern const int functions[] __asm__("_functions");

static void
turns(void)
{
	static union { uint64_t word[40]; unsigned char byte[320]; } state;
	uint64_t x = 88172645463325252u, sum = 0;
	long group = 0;

	for (int turn = 0; turn < TURNS; turn++) {
		for (int i = 0; i < FUNCTIONS; i++) {
			for (int k = 0; k < 40; k++) {
				x ^= x << 13, x ^= x >> 7, x ^= x << 17;
				state.word[k] = (x & 3) == 0 ? x & 0xff : (x & 3) == 1 ? -(x & 0xffff) : x;
			}
			((void (*)(void *))((const char *)functions + functions[i]))(&state);
			for (int k = 0; k < 40; k++)
				sum = (sum ^ state.word[k]) * 0x9E3779B97F4A7C15u, sum ^= sum >> 29;
			if (i % GROUP == GROUP - 1) {
				say_group(group, sum);
				group++, sum = 0;
			}
		}
	}
}

#ifdef __linux__
int
main(void)
{
	turns();
	return 0;
}
#else
__attribute__((noreturn, used)) static void
run(void)
{
	long status = 0;

	console = call(SYS_open, (long)"/dev/console", 2, 0, 0, 0, 0);
	for (int i = 0; i < 2; i++) {
		int is_child = 0;
		fork_self(&is_child);
		if (is_child) {
			turns();
			call(SYS_exit, wrong > 200 ? 200 : wrong, 0, 0, 0, 0, 0);
		}
	}
	for (int i = 0; i < 2; i++) {
		call(SYS_wait4, -1, (long)&status, 0, 0, 0, 0);
		wrong += (status >> 8 & 255) + (status & 127) * 1000;
	}
	report("UVM-INIT wrong in all: ", wrong);
	end();
}
#endif
