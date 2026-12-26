/* Process 1 on Intel: a static program, so that no dyld runs in process 1.
 *
 * In process 1 dyld looks for a file behind each of the 1000 libraries in its cache, to tell
 * other processes whether any was replaced (kern.dyld_flags, which only process 1 may set).
 * This program says that none was, runs uvm-init as its child, and becomes launchd when
 * uvm-init asks for it.
 * It has no libc: Apple has no static one. */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/event.h>
#include <sys/fcntl.h>
#include <sys/signal.h>
#include <sys/wait.h>
#include "uvm.h"

#define INIT "/usr/local/uvm/uvm-init"
#define WARM "/usr/local/uvm/warm"
#define HELPERS 3
#define SIGNERS 3
static int helpers = HELPERS;
#define LAUNCHD "/sbin/launchd.apple"
#define FORCE_CUSTOMER_CACHE 1ull
#ifndef RB_HALT
#define RB_HALT 8
#endif

enum {
	SYS_exit = 1, SYS_fork = 2, SYS_read = 3, SYS_write = 4, SYS_open = 5, SYS_close = 6, SYS_wait4 = 7, SYS_access = 33, SYS_kill = 37, SYS_reboot = 55, SYS_setpriority = 96, SYS_sigaction = 46, SYS_pread = 153, SYS_execve = 59,
	SYS_fcntl = 92, SYS_sysctl = 202, SYS_gettimeofday = 116, SYS_select = 93, SYS_sysctlbyname = 274, SYS_kqueue = 362, SYS_kevent = 363,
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

static void sleep_us(long us)
{
	long tv[2] = {us / 1000000, us % 1000000};
	SYS(SYS_select, 0, 0, 0, 0, tv, 0);
}

static void run(const char *path, const char *arg)
{
	const char *argv[] = {path, arg, arg ? "                                                                " : 0, 0}, *env[] = {0};
	handle_all((void *)SIG_DFL);
	SYS(SYS_execve, path, argv, env, 0, 0, 0);
}

static long sysctl_read(const char *name, size_t len, void *out, size_t *size)
{
	long r = SYS(SYS_sysctlbyname, name, len, out, size, 0, 0);
#if UVM_OLD	/* macOS 10.9 has no such system call; its libc asks for the name's number first, as here */
	int number[12];
	size_t bytes = sizeof number;
	if (r < 0 && SYS(SYS_sysctl, ((int[]){0, 3}), 2, number, &bytes, name, len) >= 0)
		r = SYS(SYS_sysctl, number, bytes / sizeof *number, out, size, 0, 0);
#endif
	return r;
}

/* The number after NAME= in the boot arguments, or OTHERWISE. */
static int choice(const char *name, int otherwise)
{
	static char args[1024];
	size_t size = sizeof args - 1;
	static const char bootargs[] = "kern.bootargs";
	sysctl_read(bootargs, sizeof bootargs - 1, args, &size);
	for (const char *p = args; *p; p++) {
		const char *a = name, *q = p;
		while (*a && *a == *q)
			a++, q++;
		int n = 0;
		if (*a || *q < '0' || *q > '9')
			continue;
		while (*q >= '0' && *q <= '9')
			n = n * 10 + *q++ - '0';
		return n;
	}
	return otherwise;
}

/* Reads what the next programs need into memory, one of HELPERS processes beside them: under a virtual
 * machine the first access to each page is slow, and other processors are idle. WARM has lines with a
 * path, each followed by lines with an offset and a length in KB. ADVISE only has the disk read all of it.
 * With NAMES the lines "?PATH" are looked up, for the file system's own blocks.
 * What comes after the line "!" is for later, the libraries of the first name lookup, and read with MORE where lookups
 * load them (hostfs.c), at a low priority and with LATER only once a command has ended, or after 2 s. */
enum { ADVISE = -1, LATER = 2 };
static void warm(int which, int names, int more)
{
	static char text[65536], data[65536];
	long fd = SYS(SYS_open, WARM, O_RDONLY, 0, 0, 0, 0), file = -1;
	long n = fd < 0 ? 0 : SYS(SYS_read, fd, text, sizeof text - 1, 0, 0, 0);
	int part = 0;
	for (char *p = text, *end = text + (n > 0 ? n : 0); p < end; p++) {
		char *line = p;
		while (p < end && *p != '\n')
			p++;
		*p = 0;
		if (*line == '!') {
			if (!more || SYS(SYS_access, "/usr/local/uvm/changed", 0, 0, 0, 0, 0) >= 0)
				break;
			SYS(SYS_setpriority, 0, 0, 20, 0, 0, 0);
			for (int i = 0; more == LATER && i < 80 && SYS(SYS_access, FIRST_COMMAND, 0, 0, 0, 0, 0) < 0; i++)
				sleep_us(25000);
			continue;
		}
		if (*line == '?') {
			if (names && part++ % helpers == which)
				SYS(SYS_access, line + 1, 0, 0, 0, 0, 0);
			continue;
		}
		if (*line == '/') {
			if (file >= 0)
				SYS(SYS_close, file, 0, 0, 0, 0, 0);
			file = SYS(SYS_open, line, O_RDONLY, 0, 0, 0, 0);
			continue;
		}
		long v[2] = {0, 0};
		for (int i = 0; i < 2; i++, line++)
			for (; *line >= '0' && *line <= '9'; line++)
				v[i] = v[i] * 10 + *line - '0';
		struct radvisory all = {v[0] << 10, (int)(v[1] << 10)};
		if (which == ADVISE && file >= 0 && v[1])
			SYS(SYS_fcntl, file, F_RDADVISE, &all, 0, 0, 0);
		for (long at = v[0] << 10, stop = (v[0] + v[1]) << 10; which >= 0 && file >= 0 && at < stop; at += (long)sizeof data)
			if (part++ % helpers == which)
				SYS(SYS_pread, file, data, stop - at < (long)sizeof data ? stop - at : (long)sizeof data, at, 0, 0);
	}
}

/* File N of the library cache: recovery has two, a whole macOS seven, named for processors since Haswell. */
static const char *cache(int n)
{
	static char path[] = CACHE "h.00";
	char *end = path + sizeof CACHE - 1;
	*end = 'h', end[1] = 0;
	if (SYS(SYS_access, path, 0, 0, 0, 0, 0) >= 0)
		end++;
	end[0] = n ? '.' : 0;
	end[1] = (char)('0' + n / 10);
	end[2] = (char)('0' + n % 10);
	end[3] = 0;
	return path;
}

/* The kernel reads a cache file's signature, up to 4 MB, when the first program asks for it, and doesn't read it again
 * for the next. dyld would only ask once uvm-init is loaded. */
static bool sign(const char *path)
{
	uint64_t head[8];
	long fd = SYS(SYS_open, path, O_RDONLY, 0, 0, 0, 0);
	if (fd < 0 || SYS(SYS_pread, fd, head, sizeof head, 0, 0, 0) != sizeof head)
		return false;
	fsignatures_t all = {.fs_blob_start = (void *)head[5], .fs_blob_size = head[6]};
	SYS(SYS_fcntl, fd, F_ADDFILESIGS_RETURN, &all, 0, 0, 0);
	SYS(SYS_close, fd, 0, 0, 0, 0, 0);
	return true;
}

/* An image made with CACHE_HASHES=later (hostfs.c) shows dyld one page of a signature, which ends with where the full one is.
 * At once, or after the first command. */
static bool sign_rest(long fd, bool at_once)
{
	bool done = false;
	uint64_t head[8];
	uint64_t rest[2];
	if (fd < 0)
		return false;
	if (SYS(SYS_pread, fd, head, sizeof head, 0, 0, 0) == sizeof head && head[6] == 4096 &&
	    SYS(SYS_pread, fd, rest, sizeof rest, head[5] + 4096 - sizeof rest, 0, 0) == sizeof rest && rest[1]) {
		for (int i = 0; !at_once && i < 80 && SYS(SYS_access, FIRST_COMMAND, 0, 0, 0, 0, 0) < 0; i++)
			sleep_us(25000);
		fsignatures_t all = {.fs_blob_start = (void *)rest[0], .fs_blob_size = rest[1]};
		done = SYS(SYS_fcntl, fd, F_ADDFILESIGS_RETURN, &all, 0, 0, 0) >= 0;
	}
	SYS(SYS_close, fd, 0, 0, 0, 0, 0);
	return done;
}

static bool sign_share(int which, int files, bool at_once)
{
	long fds[100 / SIGNERS + 1];
	/* All before the wait, as a layer may be mounted over them. */
	for (int i = which, n = 0; i < files; i += SIGNERS)
		fds[n++] = SYS(SYS_open, cache(i), O_RDONLY, 0, 0, 0, 0);
	for (int i = which, n = 0; i < files; i += SIGNERS)
		if (!sign_rest(fds[n++], i ? true : at_once))
			return false;
	return true;
}

/* SIGNED holds the time at which all files' signatures were complete, in us of the kernel's clock. Until then the kernel kills hardened
 * programs that use a page without a hash, so several processes share the files. */
static void sign_all(bool at_once)
{
	uint64_t now = 0;
	long day[2];
	char text[24];
	int n = sizeof text, files = 1, status = 0;
	while (SYS(SYS_access, cache(files), 0, 0, 0, 0, 0) >= 0)
		files++;
	for (int i = 1; i < SIGNERS && i < files; i++)
		if (fork_() == 0)
			SYS(SYS_exit, sign_share(i, files, at_once) ? 0 : 1, 0, 0, 0, 0, 0);
	bool all = sign_share(0, files, at_once);
	while (SYS(SYS_wait4, -1, &status, 0, 0, 0, 0) > 0)
		all = all && WIFEXITED(status) && WEXITSTATUS(status) == 0;
	if (!all)
		return;
	SYS(SYS_gettimeofday, day, 0, &now, 0, 0, 0);
	now /= 1000;
	for (text[--n] = '\n'; n && now; now /= 10)
		text[--n] = (char)('0' + now % 10);
	for (long i = 0, fd; i < 400; i++, sleep_us(5000))
		if ((fd = SYS(SYS_open, SIGNED, O_WRONLY | O_CREAT, 0644, 0, 0, 0)) >= 0) {
			SYS(SYS_write, fd, text + n, sizeof text - (size_t)n, 0, 0, 0);
			break;
		}
}

void *memset(void *p, int c, unsigned long n)
{
	for (volatile char *q = p; n--; q++)
		*q = (char)c;
	return p;
}

/* What Apple's launchd does as well: only process 1 may set the version that the kernel tells programs, once. Chromium ends itself without it. */
static void tell_version(void)
{
	static const char file[] = "/System/Library/CoreServices/SystemVersion.plist", name[] = "kern.osproductversion", key[] = "<key>ProductVersion</key>";
	static char text[4096];
	long fd = SYS(SYS_open, file, O_RDONLY, 0, 0, 0, 0);
	if (fd < 0 || SYS(SYS_read, fd, text, sizeof text - 1, 0, 0, 0) < 0)
		return;
	SYS(SYS_close, fd, 0, 0, 0, 0, 0);
	for (char *p = text; *p; p++) {
		size_t n = 0;
		while (key[n] && p[n] == key[n])
			n++;
		if (key[n])
			continue;
		for (p += n; *p && *p != '>'; p++)
			;
		for (n = 1; *p && p[n] && p[n] != '<'; n++)
			;
		if (n > 1)
			SYS(SYS_sysctlbyname, name, sizeof name - 1, 0, 0, p + 1, n - 1);
		return;
	}
}

__attribute__((used, noreturn)) void start(void)
{
	static const char flags_name[] = "kern.dyld_flags";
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
	/* 1: helpers, 2: the disk's reads asked for first, 4: helpers look up names as well,
	 * 8: they go on with what is needed later,
	 * 16: but after the first command, 32: the first two begin with the signatures of the library cache,
	 * 128: leave out the rest of the cache's signature,
	 * 256: hand it over only after the first command, if the VMM lets programs use pages without a hash (uvm.hold=0),
	 * 512: one helper less. */
	int ahead = choice("uvm.warm=", 287);
	if (choice("uvm.hold=", 1))
		ahead &= ~256;
	helpers -= ahead >> 9 & 1;
	if (ahead & 2)
		warm(ADVISE, 0, 0);
	for (int first = 1, halting = 0;; first = 0, sleep_us(1000000)) {
		int status = 0;
		long pid = fork_(), ended;
		if (pid == 0) {
			run(INIT, "init");
			SYS(SYS_exit, 1, 0, 0, 0, 0, 0);
		}
		for (int i = 0; first && (ahead & 1) && i < helpers; i++)
			if (fork_() == 0) {
				for (int n = i; ahead & 32 && sign(cache(n)); n += helpers)
					;
				warm(i, ahead & 4, !(ahead & 8) ? 0 : ahead & 16 ? LATER : 1);
				SYS(SYS_exit, 0, 0, 0, 0, 0, 0);
			}
		if (first && !(ahead & 128) && fork_() == 0) {
			sign_all(!(ahead & 256));
			SYS(SYS_exit, 0, 0, 0, 0, 0, 0);
		}
		if (first)
			tell_version();
		do {
			struct kevent e = {0};
			long wait[2] = {5, 0};
			while ((ended = SYS(SYS_wait4, -1, &status, WNOHANG, 0, 0, 0)) > 0 && ended != pid)
				;
			if (ended != pid && SYS(SYS_kevent, kq, 0, 0, &e, 1, wait) == 1 && e.ident != SIGCHLD) {
				halting |= e.ident == SIGTERM || e.ident == SIGINT;
				SYS(SYS_kill, pid, e.ident, 1, 0, 0, 0);
			}
		} while (pid > 0 && ended != pid);
		while (halting) {
			SYS(SYS_reboot, RB_HALT, 0, 0, 0, 0, 0);
			sleep_us(1000000);
		}
		if (WIFEXITED(status) && (WEXITSTATUS(status) == EXIT_FOR_LAUNCHD || WEXITSTATUS(status) == EXIT_FOR_LAUNCHD_ANEW)) {
			static const char pivot[] = "vm.shared_region_pivot";
			int on = 1;
			if (WEXITSTATUS(status) == EXIT_FOR_LAUNCHD_ANEW)
				SYS(SYS_sysctlbyname, pivot, sizeof pivot - 1, 0, 0, &on, sizeof on);
			run(LAUNCHD, 0);
			handle_all((void *)SIG_IGN);
			handle(SIGCHLD, (void *)SIG_DFL);
		}
	}
}

__asm__(".globl _begin\n_begin:\n\txorl %ebp, %ebp\n\tandq $-16, %rsp\n\tcall _start\n");
