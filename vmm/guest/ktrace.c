/* ktrace: prints what the kernel recorded since boot (boot arguments trace=EVENTS
 * trace_typefilter=C3,C4,C1f,S0130): times in ms of uptime, process, event, arguments,
 * and for file lookups the path. ktrace -b writes the records as they are, for tools/budget.py: a header, the threads' names, the events. */
#include <mach/mach_time.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>

struct event {
	uint64_t time, arg[4], thread;
	uint32_t id, cpu;
	uint64_t unused;
};
struct thread_name {
	uint64_t thread;
	int valid;
	char name[20];
};

#define KDREADTR 10
#define KDTHRMAP 12
#define VFS_LOOKUP 0x03010090

static struct {
	uint64_t thread;
	char path[260];
	size_t len;
} open_paths[64];

static int kd(int what, void *p, size_t *len)
{
	int mib[] = {CTL_KERN, KERN_KDEBUG, what};
	return sysctl(mib, 3, p, len, NULL, 0);
}

static int write_all(const void *p, size_t len)
{
	return fwrite(p, 1, len, stdout) == len ? 0 : 1;
}

int main(int argc, char **argv)
{
	static struct thread_name names[4096];
	size_t max = 1 << 20, len = sizeof names;
	struct event *e = malloc(max * sizeof *e);
	int stop[] = {CTL_KERN, KERN_KDEBUG, 3, 0};
	mach_timebase_info_data_t tb;
	mach_timebase_info(&tb);
	size_t none = 0;
	sysctl(stop, 4, NULL, &none, NULL, 0);
	size_t n_names = kd(KDTHRMAP, names, &len) ? 0 : len / sizeof *names;
	len = max * sizeof *e;
	if (kd(KDREADTR, e, &len)) {
		perror("reading the trace");
		return 1;
	}
	if (argc > 1 && strcmp(argv[1], "-b") == 0) {
		struct { char magic[8]; uint32_t numer, denom; uint64_t tsc, now, names, events; } h =
		    {"UVMKTRC1", tb.numer, tb.denom, 0, 0, n_names, len};
#ifdef __x86_64__
		uint64_t best = ~0ull;
		for (int i = 0; i < 1000; i++) {
			uint64_t a = __builtin_ia32_rdtsc(), now = mach_absolute_time(), b = __builtin_ia32_rdtsc();
			if (b - a < best)
				best = b - a, h.tsc = a + (b - a) / 2, h.now = now;
		}
#endif
		return write_all(&h, sizeof h) || write_all(names, n_names * sizeof *names) ||
		    write_all(e, len * sizeof *e) || fflush(stdout) != 0;
	}
	for (size_t i = 0; i < len; i++) {
		const char *name = "";
		uint32_t id = e[i].id & ~3u;
		double ms = (double)(e[i].time & 0x00ffffffffffffff) * tb.numer / tb.denom / 1e6;
		for (size_t k = 0; k < n_names; k++)
			if (names[k].thread == e[i].thread)
				name = names[k].name;
		if (id == VFS_LOOKUP) {
			size_t s = 0, first = e[i].id & 1 ? 1 : 0;
			while (s < 63 && open_paths[s].thread != e[i].thread && open_paths[s].thread)
				s++;
			if (first)
				open_paths[s].len = 0;
			open_paths[s].thread = e[i].thread;
			size_t add = (4 - first) * 8;
			if (open_paths[s].len + add < sizeof open_paths[s].path)
				memcpy(open_paths[s].path + open_paths[s].len, e[i].arg + first, add), open_paths[s].len += add;
			open_paths[s].path[open_paths[s].len] = 0;
			if (e[i].id & 2)
				printf("%.3f %llx %-16s LOOKUP %s\n", ms, e[i].thread, name, open_paths[s].path);
			continue;
		}
		printf("%.3f %llx %-16s %08x%s %llx %llx %llx %llx\n", ms, e[i].thread, name, id,
		       e[i].id & 1 ? " start" : e[i].id & 2 ? " end" : "", e[i].arg[0], e[i].arg[1], e[i].arg[2], e[i].arg[3]);
	}
	return 0;
}
