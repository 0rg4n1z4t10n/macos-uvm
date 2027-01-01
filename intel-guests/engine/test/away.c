/*
 * Programs that are away while the list of translated code is emptied, as process 1 of a kernel: five count in a loop of many instructions on fewer processors and write
 * to new memory, so faults and interrupts stop them in the middle of a block, and another makes new code all the time. Run with a small list (UVM_VMM_ENGINE_OWN_MB=2).
 */
#include "xnu.h"

enum { COUNTERS = 5, MAKERS = 1, ROUNDS = 14, TURNS = 8000, CODE = 1 << 18, FUNCTION = 256, STEPS = 20 };

__attribute__((noinline)) static uint64_t
count(uint64_t turns, uint64_t *out)
{
	uint64_t a = 1, b = 2, c = 3, d = 4;

	while (turns--) {
		__asm__ volatile(
			"addq %1, %0\n\trolq $7, %1\n\txorq %0, %1\n\tleaq 5(%2,%0), %2\n\tsubq %2, %3\n\trorq $11, %3\n\taddq %3, %1\n\txorq $0x55, %0\n\t"
			"addq %2, %0\n\trolq $3, %2\n\txorq %3, %2\n\tleaq 9(%3,%1), %3\n\tsubq %0, %1\n\trorq $5, %1\n\taddq %1, %2\n\txorq $0x33, %3\n\t"
			"movq %0, (%4)\n\taddq $64, %4\n\taddq %1, %3\n\t"
			: "+r"(a), "+r"(b), "+r"(c), "+r"(d), "+r"(out) : : "cc", "memory");
	}
	return a ^ b ^ c ^ d;
}

static uint64_t
count_plainly(uint64_t turns)
{
	uint64_t a = 1, b = 2, c = 3, d = 4;
#define LEFT(x, n) ((x) << (n) | (x) >> (64 - (n)))
	while (turns--) {
		a += b, b = LEFT(b, 7), b ^= a, c = c + a + 5, d -= c, d = LEFT(d, 53), b += d, a ^= 0x55;
		a += c, c = LEFT(c, 3), c ^= d, d = d + b + 9, b -= a, b = LEFT(b, 59), c += b, d ^= 0x33, d += b;
	}
	return a ^ b ^ c ^ d;
}

static long
make(uint32_t seed)
{
	long wrong = 0;

	for (int round = 0; round < ROUNDS; round++) {
		uint8_t *code = (uint8_t *)call(SYS_mmap, 0, CODE, 7, 0x1002, -1, 0);
		uint32_t sum = 0, expected = 0;
		for (int at = 0; at < CODE; at += FUNCTION) {
			const uint32_t x = seed = seed * 1664525 + 1013904223;
			uint8_t *p = code + at;
			*p++ = 0xb8, *(uint32_t *)p = x, p += 4;
			uint32_t y = x;
			for (int step = 0; step < STEPS; step++) {
				*p++ = 0x35, *(uint32_t *)p = at * 65599, p += 4;
				*p++ = 0x05, *(uint32_t *)p = x + step, p += 4;
				y = (y ^ (uint32_t)at * 65599) + x + step;
			}
			*p++ = 0xc3;
			expected += y;
		}
		for (int at = 0; at < CODE; at += FUNCTION)
			sum += ((uint32_t (*)(void))(code + at))();
		wrong += sum != expected;
		call(SYS_munmap, (long)code, CODE, 0, 0, 0, 0);
	}
	return wrong;
}

__attribute__((noreturn, used)) static void
run(void)
{
	long status = 0, wrong = 0;

	console = call(SYS_open, (long)"/dev/console", 2, 0, 0, 0, 0);
	for (int i = 0; i < COUNTERS + MAKERS; i++) {
		int is_child = 0;
		fork_self(&is_child);
		if (is_child) {
			if (i < MAKERS)
				wrong = make(i + 1);
			else
				for (int k = 0; k < 100; k++) {
					uint8_t *own = (uint8_t *)call(SYS_mmap, 0, 4096, 7, 0x1002, -1, 0);
					for (int at = 0; at < 256; at++)
						own[at] = ((const uint8_t *)count)[at];
					uint64_t *fresh = (uint64_t *)call(SYS_mmap, 0, (TURNS + k) * 64, 3, 0x1002, -1, 0);
					wrong += ((uint64_t (*)(uint64_t, uint64_t *))own)(TURNS + k, fresh) != count_plainly(TURNS + k);
					call(SYS_munmap, (long)fresh, (TURNS + k) * 64, 0, 0, 0, 0);
				}
			call(SYS_exit, wrong > 200 ? 200 : wrong, 0, 0, 0, 0, 0);
		}
	}
	for (int i = 0; i < COUNTERS + MAKERS; i++) {
		call(SYS_wait4, -1, (long)&status, 0, 0, 0, 0);
		wrong += (status >> 8 & 255) + (status & 127) * 1000;
	}
	report("UVM-INIT wrong in all: ", wrong);
	end();
}
