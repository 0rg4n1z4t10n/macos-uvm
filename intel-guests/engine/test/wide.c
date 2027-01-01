/* Process 1 and 8 children that each enter 40,000 functions twice, by a pointer: more than the engine's first table of an address space holds. */
#include "xnu.h"

enum { FUNCTIONS = 40000, SIZE = 32, CHILDREN = 8, AT_ONCE = 4 };

__asm__ (
    ".p2align 12\n_functions:\n"
    ".rept 40000\n.p2align 5\nleal (. - _functions)(%rdi), %eax\nretq\n.endr\n.p2align 5\n");
extern const char functions[];

static long
work(int turns, int seed)
{
	long wrong = 0;

	for (int turn = 0; turn < turns; turn++) {
		for (int i = 0; i < FUNCTIONS; i++) {
			int n = (i * 7919 + seed) % FUNCTIONS;
			int (*volatile f)(int) = (int (*)(int))(functions + (long)n * SIZE);
			wrong += f(turn) != turn + n * SIZE;
		}
	}
	return wrong;
}

__attribute__((noreturn, used)) static void
run(void)
{
	long bad, status = 0;

	console = call(SYS_open, (long)"/dev/console", 2, 0, 0, 0, 0);
	bad = work(2, 0);
	report("UVM-INIT wrong in the first process: ", bad);
	for (int i = 0; i < CHILDREN + AT_ONCE - 1; i++) {
		int is_child = 0;
		if (i < CHILDREN && fork_self(&is_child) < 0) {
			bad += 1000000;
		}
		if (is_child) {
			long wrong = work(2, i * 1000);
			call(SYS_exit, wrong > 99 ? 99 : wrong, 0, 0, 0, 0, 0);
		}
		if (i >= AT_ONCE - 1) {
			call(SYS_wait4, -1, (long)&status, 0, 0, 0, 0);
			bad += (status >> 8 & 255) + (status & 127) * 1000;
		}
	}
	report("UVM-INIT wrong in all: ", bad);
	end();
}
