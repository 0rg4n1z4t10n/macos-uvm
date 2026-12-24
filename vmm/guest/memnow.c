/* Test tool: memnow [-r] [-w] [MB], or memnow -n MB, which only tries to lock that much once. Can a program lock memory and use a lot of it right after the start? Says when, in seconds of uptime.
 * -r: first raises the limit on locked memory by the pages that aren't set up yet, which count as locked. -w: tries to lock
 * 1 MB and 100 MB until it works. */
#include <errno.h>
#include <mach/mach.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

static double uptime(void)
{
	struct timespec t;
	clock_gettime(CLOCK_UPTIME_RAW, &t);
	return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

static unsigned char *map(size_t size)
{
	void *p = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
	return p == MAP_FAILED ? NULL : p;
}

static unsigned wired(void)
{
	vm_statistics64_data_t s;
	mach_msg_type_number_t n = HOST_VM_INFO64_COUNT;
	if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&s, &n) != KERN_SUCCESS)
		return 0;
	return (unsigned)(((uint64_t)s.wire_count << 12) >> 20);
}

static int lock(size_t mb, double until)
{
	unsigned char *p = map(mb << 20);
	unsigned tries = 0, before;
	int error;

	do {
		double now = uptime();
		before = wired();
		error = p == NULL ? ENOMEM : mlock(p, mb << 20) != 0 ? errno : 0;
		if (tries++ == 0 || error == 0)
			printf("mlock %zu MB %.3f %s, wired %u MB\n", mb, now, error ? strerror(error) : "ok", before);
		if (error != 0 && now < until)
			usleep(20000);
	} while (error != 0 && uptime() < until);
	if (p != NULL)
		munmap(p, mb << 20);
	return error;
}

/* Page structs exist for vm.pages pages. What the kernel itself takes at its start (some 313 MB) never gets any. */
static void raise_limit(void)
{
	uint64_t memory = 0, limit = 0, taken = 320 << 20;
	unsigned pages = 0;
	size_t a = sizeof(memory), b = sizeof(limit), c = sizeof(pages);
	int error = sysctlbyname("hw.memsize", &memory, &a, NULL, 0) | sysctlbyname("vm.global_user_wire_limit", &limit, &b, NULL, 0) |
	    sysctlbyname("vm.pages", &pages, &c, NULL, 0);
	uint64_t missing = memory - ((uint64_t)pages << 12), raised = limit + (missing > taken ? missing - taken : 0);
	if (error == 0)
		error = sysctlbyname("vm.global_user_wire_limit", NULL, NULL, &raised, sizeof(raised));
	printf("limit %llu to %llu MB, %u pages %s\n", (unsigned long long)(limit >> 20), (unsigned long long)(raised >> 20), pages, error ? strerror(errno) : "ok");
}

int main(int argc, char **argv)
{
	int more = argc > 1 && strcmp(argv[1], "-r") == 0;
	argc -= more, argv += more;
	int wait = argc > 1 && strcmp(argv[1], "-w") == 0, error;
	size_t size = (size_t)(argc > 1 + wait ? atoi(argv[1 + wait]) : 0) << 20, bad = 0, length = sizeof(uint64_t);
	uint64_t limit = 0;
	double began;
	unsigned char *p;

	setvbuf(stdout, NULL, _IOLBF, 0);
	if (argc > 2 && strcmp(argv[1], "-n") == 0)
		return lock((size_t)atoi(argv[2]), 0) != 0;
	if (more)
		raise_limit();
	error = lock(1, wait ? uptime() + 60 : 0);
	if (wait) {
		error |= lock(100, uptime() + 60);
		sysctlbyname("vm.global_user_wire_limit", &limit, &length, NULL, 0);
		printf("limit %llu MB\n", (unsigned long long)(limit >> 20));
	}
	if (size == 0)
		return error != 0;
	began = uptime();
	if ((p = map(size)) == NULL) {
		printf("use %.3f %s\n", began, strerror(errno));
		return 1;
	}
	for (size_t i = 0; i < size; i += 4096)
		*(size_t *)(p + i) = i ^ 0x5a5a5a5a;
	for (size_t i = 0; i < size; i += 4096)
		bad += *(size_t *)(p + i) != (i ^ 0x5a5a5a5a);
	printf("use %.3f %zu MB in %.3f s, %zu pages wrong\n", began, size >> 20, uptime() - began, bad);
	return bad != 0 || error != 0;
}
