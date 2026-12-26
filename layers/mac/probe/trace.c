/* Loaded into a program with DYLD_INSERT_LIBRARIES: says where it was when it ended itself, in the file TRACE or on stderr. */
#include <dlfcn.h>
#include <execinfo.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>

static const int fatal[] = {SIGABRT, SIGTRAP, SIGILL, SIGSEGV, SIGBUS, SIGSYS};

static char why[1000];

static void say(int n)
{
	void *at[60];
	char line[1200];
	const char *path = getenv("TRACE");
	int fd = path ? open(path, O_WRONLY | O_CREAT | O_APPEND, 0644) : 2, depth = backtrace(at, 60);

	dprintf(fd, "== %s ended by signal %d%s\n", getprogname(), n, why);
	for (int i = 1; i < depth && i < 45; i++) {
		Dl_info d;
		if (!dladdr(at[i], &d))
			continue;
		const char *file = strrchr(d.dli_fname, '/');
		snprintf(line, sizeof line, "  %s %.150s + %ld (0x%lx)\n", file ? file + 1 : d.dli_fname, d.dli_sname ? d.dli_sname : "?",
		    d.dli_sname ? (long)((char *)at[i] - (char *)d.dli_saddr) : 0, (long)((char *)at[i] - (char *)d.dli_fbase));
		write(fd, line, strlen(line));
	}
	for (uint32_t i = 0; i < _dyld_image_count(); i++) {
		unsigned long size;
		const uint64_t *info = (const uint64_t *)getsectiondata((const struct mach_header_64 *)_dyld_get_image_header(i), "__DATA", "__crash_info", &size);
		if (!info)
			info = (const uint64_t *)getsectiondata((const struct mach_header_64 *)_dyld_get_image_header(i), "__DATA_DIRTY", "__crash_info", &size);
		if (info && size >= 32 && info[1] > 4096)
			dprintf(fd, "  message of %s: %.600s\n", strrchr(_dyld_get_image_name(i), '/'), (const char *)info[1]);
	}
	signal(n, SIG_DFL);
	raise(n);
}

static int own_sigaction(int n, const struct sigaction *new, struct sigaction *old)
{
	for (unsigned i = 0; new && i < sizeof fatal / sizeof *fatal; i++)
		if (n == fatal[i])
			new = NULL;
	return sigaction(n, new, old);
}

extern void abort_with_payload(uint32_t, uint64_t, void *, uint32_t, const char *, uint64_t), abort_with_reason(uint32_t, uint64_t, const char *, uint64_t);
extern int terminate_with_payload(int, uint32_t, uint64_t, void *, uint32_t, const char *, uint64_t), terminate_with_reason(int, uint32_t, uint64_t, const char *, uint64_t);

static void own_abort_payload(uint32_t space, uint64_t code, void *data, uint32_t size, const char *text, uint64_t flags)
{
	snprintf(why, sizeof why, ", on its own: reason %u code %llu %.900s", space, code, text ? text : "");
	say(SIGABRT);
}

static void own_abort(uint32_t space, uint64_t code, const char *text, uint64_t flags)
{
	own_abort_payload(space, code, NULL, 0, text, flags);
}

static int own_terminate_payload(int pid, uint32_t space, uint64_t code, void *data, uint32_t size, const char *text, uint64_t flags)
{
	snprintf(why, sizeof why, ", process %d ended by %d: reason %u code %llu %.900s", pid, getpid(), space, code, text ? text : "");
	say(SIGABRT);
	return 0;
}

static int own_terminate(int pid, uint32_t space, uint64_t code, const char *text, uint64_t flags)
{
	return own_terminate_payload(pid, space, code, NULL, 0, text, flags);
}

__attribute__((used, section("__DATA,__interpose"))) static const struct { const void *a, *b; } swap[] = {
	{own_sigaction, sigaction}, {own_abort_payload, abort_with_payload}, {own_abort, abort_with_reason},
	{own_terminate_payload, terminate_with_payload}, {own_terminate, terminate_with_reason},
};

__attribute__((constructor)) static void begin(void)
{
	static char stack[1 << 17];
	stack_t s = {.ss_sp = stack, .ss_size = sizeof stack};
	struct sigaction a = {.sa_handler = say, .sa_flags = SA_ONSTACK | SA_NODEFER};

	sigaltstack(&s, NULL);
	for (unsigned i = 0; i < sizeof fatal / sizeof *fatal; i++)
		sigaction(fatal[i], &a, NULL);
}
