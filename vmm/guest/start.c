/* uvm-start: what the kernel starts as process 1 before uvm-init, x86_64 only.
 *
 * A static program without dyld, so it runs as soon as the kernel does. Its children read the
 * parts of files that a boot is about to need (warm.txt) into memory in large pieces, while it
 * becomes uvm-init: read page by page as they are touched, the same parts take far longer. */
#include <stddef.h>
#include <stdint.h>

#define INIT "/usr/local/uvm/uvm-init"
#define APPLE "/sbin/launchd.apple"
#define LIST "/usr/local/uvm/warm.txt"
#define READERS 4
#define PIECE (1 << 20)

enum { SYS_exit = 1, SYS_fork = 2, SYS_read = 3, SYS_open = 5, SYS_close = 6, SYS_execve = 59,
	SYS_gettimeofday = 116, SYS_pread = 153 };

static long call(long number, long a, long b, long c, long d)
{
	register long r10 __asm__("r10") = d;
	unsigned char failed;
	long r;
	__asm__ volatile("syscall" : "=a"(r), "=@ccc"(failed), "+d"(c), "+r"(r10)
	    : "a"(0x2000000 | number), "D"(a), "S"(b) : "rcx", "r8", "r9", "r11", "memory", "cc");
	return failed ? -1 : number == SYS_fork && c ? 0 : r;
}

static char list[64 << 10], piece[PIECE];

static const char *number(const char *p, long *v)
{
	for (*v = 0; *p >= '0' && *p <= '9'; p++)
		*v = *v * 10 + *p - '0';
	return *p == ' ' ? p + 1 : p;
}

/* "=/path" names a file, "OFFSET LENGTH" (KB) a part of the last one named. */
static void read_parts(int reader)
{
	long fd = -1, turn = 0;
	for (char *p = list, *next; *p; p = next) {
		for (next = p; *next && *next != '\n'; next++)
			;
		if (*next)
			*next++ = 0;
		if (*p == '=') {
			if (fd >= 0)
				call(SYS_close, fd, 0, 0, 0);
			fd = call(SYS_open, (long)(p + 1), 0, 0, 0);
		} else if (fd >= 0) {
			long at, len;
			number(number(p, &at), &len);
			for (at <<= 10, len <<= 10; len > 0; at += PIECE, len -= PIECE)
				if (turn++ % READERS == reader)
					call(SYS_pread, fd, (long)piece, len < PIECE ? len : PIECE, at);
		}
	}
}

__attribute__((used)) void start_c(long *stack)
{
	static char began[40] = "UVM_START_NS=";
	static char *env[64];
	char **argv = (char **)(stack + 1), **e = argv + stack[0] + 1;
	struct { long s; int us, pad; } wall;
	uint64_t up = 0;
	int n = 0;

	call(SYS_gettimeofday, (long)&wall, 0, (long)&up, 0);
	for (; *e && n < 62; e++)
		env[n++] = *e;
	env[n] = began;
	char *p = began + 32;
	do
		*--p = (char)('0' + up % 10);
	while (up /= 10);
	for (char *to = began + 13; (*to = *p); to++, p++)
		;

	long fd = call(SYS_open, (long)LIST, 0, 0, 0);
	if (fd >= 0 && call(SYS_read, fd, (long)list, sizeof list - 1, 0) > 0)
		for (int i = 0; i < READERS; i++)
			if (call(SYS_fork, 0, 0, 0, 0) == 0) {
				read_parts(i);
				call(SYS_exit, 0, 0, 0, 0);
			}
	call(SYS_close, fd, 0, 0, 0);
	call(SYS_execve, (long)INIT, (long)argv, (long)env, 0);
	call(SYS_execve, (long)APPLE, (long)argv, (long)env, 0);
	call(SYS_exit, 1, 0, 0, 0);
}

__asm__(".globl _start\n_start:\n\txorl %ebp, %ebp\n\tmovq %rsp, %rdi\n\tandq $-16, %rsp\n\tcall _start_c\n");
