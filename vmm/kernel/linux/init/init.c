/* Process 1 for the Linux runs: a static program that says hello, looks around and counts a few seconds. */
#include <stdint.h>

#define SYSCALL(n) (0x2000000 | (n))
enum { SYS_exit = 1, SYS_fork = 2, SYS_write = 4, SYS_open = 5, SYS_wait4 = 7, SYS_getpid = 20, SYS_reboot = 55, SYS_munmap = 73, SYS_select = 93, SYS_mmap = 197, SYS_sysctl = 202, SYS_mlock = 203, SYS_sysctlbyname = 274 };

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

/* The processor's own clock, to compare with the time at which the line arrives outside. */
static void
clock_line(void)
{
	report("UVM-INIT clock: ", (long)__builtin_ia32_rdtsc());
}

static int has(const char *text, const char *word);

static long
sysctl(const char *name, void *value, long size)
{
	long ret = call(SYS_sysctlbyname, (long)name, length(name), (long)value, (long)&size, 0, 0);

	if (ret < 0) {
		/* Before macOS 10.10 there is no such call: ask for the numbers of the name first. */
		int find[2] = { 0, 3 }, oid[24];
		long oid_size = sizeof(oid);
		ret = call(SYS_sysctl, (long)find, 2, (long)oid, (long)&oid_size, (long)name, length(name));
		if (ret >= 0) {
			ret = call(SYS_sysctl, (long)oid, oid_size / 4, (long)value, (long)&size, 0, 0);
		}
	}
	return ret;
}

static int
has(const char *text, const char *word)
{
	for (; *text; text++) {
		long i = 0;
		while (word[i] && text[i] == word[i]) {
			i++;
		}
		if (!word[i]) {
			return 1;
		}
	}
	return 0;
}

static void
free_pages(void)
{
	uint32_t pages = 0;

	sysctl("vm.page_free_count", &pages, sizeof(pages));
	report("UVM-INIT free pages: ", pages);
}

/* With uvm_touch=1 among the boot arguments: use a quarter of the memory at once, then see that it holds what was written. */
static void
touch(void)
{
	static char args[1024];
	uint64_t size = 0, wrong = 0;
	uint64_t *p;

	if (sysctl("kern.bootargs", args, sizeof(args) - 1) < 0 || !has(args, "uvm_touch=1")) {
		return;
	}
	sysctl("hw.memsize", &size, sizeof(size));
	size /= 4;
	free_pages();
	p = (uint64_t *)call(SYS_mmap, 0, (long)size, 3, 0x1002, -1, 0);
	for (uint64_t i = 0; i < size / 8; i += 512) {
		wrong += p[i] != 0;
		p[i] = i;
	}
	free_pages();
	for (uint64_t i = 0; i < size / 8; i += 512) {
		wrong += p[i] != i;
	}
	call(SYS_munmap, (long)p, (long)size, 0, 0, 0, 0);
	report("UVM-INIT touched MB: ", (long)(size >> 20));
	report("UVM-INIT wrong pages: ", (long)wrong);
	pause_ms(500);
	free_pages();
}

static long
fork(void)
{
	long child;
	unsigned char carry;
	int is_child;

	__asm__ volatile ("syscall; setc %1" : "=a" (child), "=qm" (carry), "=d" (is_child) : "a" (SYSCALL(SYS_fork)) : "rcx", "r11", "memory", "cc");
	return carry ? -child : is_child ? 0 : child;
}

static uint64_t
fill(uint64_t size)
{
	uint64_t *p = (uint64_t *)call(SYS_mmap, 0, (long)size, 3, 0x1002, -1, 0), wrong = 0;

	for (uint64_t i = 0; i < size / 8; i += 512) {
		p[i] = i + 1;
	}
	for (uint64_t i = 0; i < size / 8; i += 512) {
		wrong += p[i] != i + 1;
	}
	return wrong;
}

/* With uvm_press=1: lock 16 MB, then four processes use 80% of the memory at once. */
static void
press(void)
{
	static char args[1024];
	uint64_t size = 0;
	uint32_t target = 0, compressed = 0;
	long status = 0, failed = 0;

	if (sysctl("kern.bootargs", args, sizeof(args) - 1) < 0 || !has(args, "uvm_press=1")) {
		return;
	}
	sysctl("hw.memsize", &size, sizeof(size));
	long p = call(SYS_mmap, 0, 16 << 20, 3, 0x1002, -1, 0);
	report("UVM-INIT lock 16 MB, 0 is right: ", call(SYS_mlock, p, 16 << 20, 0, 0, 0, 0));
	call(SYS_munmap, p, 16 << 20, 0, 0, 0, 0);
	for (int i = 0; i < 4; i++) {
		if (fork() == 0) {
			call(SYS_exit, fill(size / 5 & ~0xfffful) != 0, 0, 0, 0, 0, 0);
		}
	}
	for (int i = 0; i < 4; i++) {
		call(SYS_wait4, -1, (long)&status, 0, 0, 0, 0);
		failed += status != 0;
	}
	report("UVM-INIT fillers with wrong pages: ", failed);
	report("UVM-INIT pages compressed: ", sysctl("vm.pageout_inactive_dirty_internal", &compressed, sizeof(compressed)) < 0 ? -1 : (long)compressed);
	sysctl("vm.vm_page_free_target", &target, sizeof(target));
	report("UVM-INIT free target: ", target);
}

__attribute__((noreturn, used)) static void
run(void)
{
	char text[128];
	long status = 0;

	console = call(SYS_open, (long)"/dev/console", 2, 0, 0, 0, 0);
	touch();
	press();
	say("UVM-INIT hello from process ");
	number(call(SYS_getpid, 0, 0, 0, 0, 0, 0));
	say("\n");
	for (int i = 0; i < 2; i++) {
		const char *name = i ? "kern.version" : "kern.osrelease";
		if (sysctl(name, text, sizeof(text)) >= 0) {
			say("UVM-INIT ");
			say(text);
			say("\n");
		}
	}
	int vnodes = 0, clusters = 0;
	sysctl("kern.maxvnodes", &vnodes, sizeof(vnodes));
	sysctl("kern.ipc.nmbclusters", &clusters, sizeof(clusters));
	report("UVM-INIT vnodes: ", vnodes);
	report("UVM-INIT network clusters: ", clusters);

	long child = fork();
	if (child == 0) {
		say("UVM-INIT hello from the child\n");
		call(SYS_exit, 7, 0, 0, 0, 0, 0);
	}
	if (child < 0) {
		report("UVM-INIT fork failed: ", child);
	} else {
		call(SYS_wait4, child, (long)&status, 0, 0, 0, 0);
		report("UVM-INIT child ended with ", (status >> 8) & 0xff);
	}
	clock_line();
	for (int i = 1; i <= 3; i++) {
		pause_ms(100);
		clock_line();
		report("UVM-INIT waited, times 100 ms: ", i);
	}
	static char args[1024];
	if (sysctl("kern.bootargs", args, sizeof(args) - 1) >= 0 && has(args, "uvm_stay=1")) {
		pause_ms(3600000);
	}
	say("UVM-INIT done\n");
	call(SYS_reboot, 0, 0, 0, 0, 0, 0);
	for (;;) {
		pause_ms(1000);
	}
}

__asm__ (".globl start\nstart:\n\txorl %ebp, %ebp\n\tandq $-16, %rsp\n\tcall _run\n");
