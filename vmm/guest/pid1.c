/* Process 1 on Intel: a static program, so that no dyld runs in process 1.
 *
 * In process 1 dyld looks for a file behind each of the 1000 libraries in its cache, to tell
 * other processes whether they have to look too (kern.dyld_system_flags). They do unless the
 * root volume is a snapshot, which ours isn't, though it is as read-only as one. This program
 * says so itself, runs uvm-init as its child, and becomes launchd when uvm-init asks for it.
 * It has no libc: Apple has no static one. */
#include <stdint.h>
#include <sys/event.h>
#include <sys/fcntl.h>
#include <sys/signal.h>
#include <sys/wait.h>
#include "uvm.h"

#define INIT "/usr/local/uvm/uvm-init"
#define LAUNCHD "/sbin/launchd.apple"
#define FORCE_CUSTOMER_CACHE 1ull

enum {
	SYS_exit = 1, SYS_fork = 2, SYS_wait4 = 7, SYS_kill = 37, SYS_sigaction = 46, SYS_execve = 59,
	SYS_fcntl = 92, SYS_select = 93, SYS_sysctlbyname = 274, SYS_kqueue = 362, SYS_kevent = 363,
};

static long call(long number, long a, long b, long c, long d, long e, long f)
{
	register long r10 __asm__("r10") = d, r8 __asm__("r8") = e, r9 __asm__("r9") = f;
	unsigned char failed;
	__asm__ volatile("syscall; setc %1" : "+a"(number), "=q"(failed), "+d"(c), "+r"(r10), "+r"(r8), "+r"(r9)
	                 : "D"(a), "S"(b) : "rcx", "r11", "memory", "cc");
	return failed ? -number : number;
}
#define SYS(n, a, b, c, d, e, f) call(0x2000000 | (n), (long)(a), (long)(b), (long)(c), (long)(d), (long)(e), (long)(f))

static long fork_(void)
{
	long pid = 0x2000000 | SYS_fork, child = 0;
	unsigned char failed;
	__asm__ volatile("syscall; setc %1" : "+a"(pid), "=q"(failed), "+d"(child) : : "rcx", "r11", "memory", "cc");
	return failed ? -pid : child ? 0 : pid;
}

/* The system call takes a trampoline after the handler, which SIG_IGN and SIG_DFL don't use. */
static void handle(int sig, void *how)
{
	struct { void *handler, *trampoline; uint32_t mask; int flags; } sa = {how, 0, 0, 0};
	SYS(SYS_sigaction, sig, &sa, 0, 0, 0, 0);
}

static void handle_all(void *how)
{
	for (int sig = 1; sig < NSIG; sig++)
		if (sig != SIGKILL && sig != SIGSTOP)
			handle(sig, how);
}

static void sleep_s(long s)
{
	long tv[2] = {s, 0};
	SYS(SYS_select, 0, 0, 0, 0, tv, 0);
}

static void run(const char *path, const char *arg)
{
	const char *argv[] = {path, arg, 0}, *env[] = {0};
	handle_all((void *)SIG_DFL);
	SYS(SYS_execve, path, argv, env, 0, 0, 0);
}

void *memset(void *p, int c, unsigned long n)
{
	for (volatile char *q = p; n--; q++)
		*q = (char)c;
	return p;
}

__attribute__((used, noreturn)) void start(void)
{
	static const char flags_name[] = "kern.dyld_system_flags";
	uint64_t flags = FORCE_CUSTOMER_CACHE;
	SYS(SYS_sysctlbyname, flags_name, sizeof flags_name - 1, 0, 0, &flags, sizeof flags);
	/* A signal that is ignored still reaches the kqueue. */
	handle_all((void *)SIG_IGN);
	handle(SIGCHLD, (void *)SIG_DFL);
	long kq = SYS(SYS_kqueue, 0, 0, 0, 0, 0, 0);
	SYS(SYS_fcntl, kq, F_SETFD, FD_CLOEXEC, 0, 0, 0);
	static const int wanted[] = {SIGCHLD, SIGUSR1, SIGTERM, SIGINT};
	for (unsigned i = 0; i < sizeof wanted / sizeof *wanted; i++) {
		struct kevent e = {.ident = (uintptr_t)wanted[i], .filter = EVFILT_SIGNAL, .flags = EV_ADD};
		SYS(SYS_kevent, kq, &e, 1, 0, 0, 0);
	}
	for (;; sleep_s(1)) {
		int status = 0;
		long pid = fork_(), ended;
		if (pid == 0) {
			run(INIT, "init");
			SYS(SYS_exit, 1, 0, 0, 0, 0, 0);
		}
		do {
			struct kevent e = {0};
			long wait[2] = {5, 0};
			while ((ended = SYS(SYS_wait4, -1, &status, WNOHANG, 0, 0, 0)) > 0 && ended != pid)
				;
			if (ended != pid && SYS(SYS_kevent, kq, 0, 0, &e, 1, wait) == 1 && e.ident != SIGCHLD)
				SYS(SYS_kill, pid, e.ident, 1, 0, 0, 0);
		} while (pid > 0 && ended != pid);
		if (WIFEXITED(status) && WEXITSTATUS(status) == EXIT_FOR_LAUNCHD) {
			run(LAUNCHD, 0);
			handle_all((void *)SIG_IGN);
			handle(SIGCHLD, (void *)SIG_DFL);
		}
	}
}

__asm__(".globl _begin\n_begin:\n\txorl %ebp, %ebp\n\tandq $-16, %rsp\n\tcall _start\n");
