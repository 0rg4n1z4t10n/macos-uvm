/* Process 1 that starts 100 copies of itself, three at a time, which run the same 64 functions: whether the engine translates them again each time. */
#include "xnu.h"

/* Code to be translated: FUNCS functions, four to a page, each with a few branches. */
#define F1(n) __attribute__((noinline, aligned(1024))) static unsigned f##n(unsigned x) { \
	for (int i = 0; i < 3; i++) { if (x & (1u << (n % 13))) x = x * 33 + n; else x ^= x >> 3; if (x % 7 == n % 7) x += 5; if (x > 1000000u * n) x -= n; } return x; }
#define F4(n) F1(n##0) F1(n##1) F1(n##2) F1(n##3)
#define F16(n) F4(n##0) F4(n##1) F4(n##2) F4(n##3)
F16(1) F16(2) F16(3) F16(4)
#define C1(n) x = f##n(x);
#define C4(n) C1(n##0) C1(n##1) C1(n##2) C1(n##3)
#define C16(n) C4(n##0) C4(n##1) C4(n##2) C4(n##3)
static unsigned work(unsigned x) { C16(1) C16(2) C16(3) C16(4) return x; }
static volatile unsigned data[4096];

__attribute__((noreturn, used)) static void
run(void)
{
	char text[128];
	long size = sizeof(text), status = 0;

	console = call(SYS_open, (long)"/dev/console", 2, 0, 0, 0, 0);
	say("UVM-INIT hello from process ");
	number(call(SYS_getpid, 0, 0, 0, 0, 0, 0));
	say("\n");
	for (int i = 0; i < 2; i++) {
		const char *name = i ? "kern.version" : "kern.osrelease";
		size = sizeof(text);
		if (call(SYS_sysctlbyname, (long)name, length(name), (long)text, (long)&size, 0, 0) >= 0) {
			say("UVM-INIT ");
			say(text);
			say("\n");
		}
	}

	long waiting[3];

	data[0] = work(1);
	for (int i = 0; i < 100; i++) {
		int is_child;
		long child = fork_self(&is_child);
		if (is_child) {
			data[1024] = work((unsigned)i);
			call(SYS_exit, (data[1024] & 1) | 6, 0, 0, 0, 0, 0);
		}
		if (child < 0) {
			report("UVM-INIT fork failed: ", -child);
			break;
		}
		waiting[i % 3] = child;
		if (i >= 2) {
			call(SYS_wait4, waiting[(i + 1) % 3], (long)&status, 0, 0, 0, 0);
		}
	}
	say("UVM-INIT forked\n");
	for (int i = 1; i <= 3; i++) {
		pause_ms(100);
		report("UVM-INIT waited, times 100 ms: ", i);
	}
	end();
}
