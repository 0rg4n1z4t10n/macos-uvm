/* What the tests' process 1 needs of XNU, which has no library to offer it. */
#include <stdint.h>

#define SYSCALL(n) (0x2000000 | (n))
enum { SYS_exit = 1, SYS_fork = 2, SYS_write = 4, SYS_open = 5, SYS_wait4 = 7, SYS_getpid = 20, SYS_munmap = 73, SYS_mprotect = 74, SYS_reboot = 55, SYS_select = 93, SYS_mmap = 197, SYS_sysctlbyname = 274 };

static long
call(long n, long a, long b, long c, long d, long e, long f)
{
	long ret;
	unsigned char carry;
	register long r10 __asm__ ("r10") = d;
	register long r8 __asm__ ("r8") = e;
	register long r9 __asm__ ("r9") = f;

	__asm__ volatile ("syscall; setc %1" : "=a" (ret), "=qm" (carry), "+d" (c), "+r" (r10), "+r" (r8), "+r" (r9)
	    : "a" (SYSCALL(n)), "D" (a), "S" (b) : "rcx", "r11", "memory", "cc");
	return carry ? -ret : ret;
}

static long console;

static long
length(const char *s)
{
	long n = 0;

	while (s[n]) {
		n++;
	}
	return n;
}

static void
say(const char *s)
{
	call(SYS_write, console, (long)s, length(s), 0, 0, 0);
}

static void
number(long n)
{
	char b[24], *p = b + sizeof(b) - 1;
	unsigned long u = n < 0 ? -n : n;

	*p = 0;
	do {
		*--p = '0' + u % 10;
	} while (u /= 10);
	if (n < 0) {
		*--p = '-';
	}
	say(p);
}

static void
report(const char *what, long n)
{
	say(what);
	number(n);
	say("\n");
}

static void
pause_ms(long ms)
{
	struct { int64_t sec; int32_t usec; } t = { ms / 1000, (int32_t)(ms % 1000 * 1000) };

	call(SYS_select, 0, 0, 0, 0, (long)&t, 0);
}

static long
fork_self(int *is_child)
{
	long child;
	unsigned char carry;

	__asm__ volatile ("syscall; setc %1" : "=a" (child), "=qm" (carry), "=d" (*is_child) : "a" (SYSCALL(SYS_fork)) : "rcx", "r11", "memory", "cc");
	*is_child = !carry && *is_child;
	return carry ? -child : child;
}

__attribute__((noreturn)) static void
end(void)
{
	say("UVM-INIT done\n");
	call(SYS_reboot, 0, 0, 0, 0, 0, 0);
	for (;;) {
		pause_ms(1000);
	}
}

__asm__ (".globl start\nstart:\n\txorl %ebp, %ebp\n\tandq $-16, %rsp\n\tcall _run\n");
