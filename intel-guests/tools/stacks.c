/*
 * uvm-stacks NAME TIMES EVERY_MS: what the threads of a program wait for, by the names of the functions that they are in, on the console, with the path if a
 * system call has one first. For Intel guests, whose recoveries come without Apple's sample.
 * uvm-stacks -stat UID PATH TIMES EVERY_MS: how long that user waits for what stat says of PATH, each time that it is more than 2 ms and in all.
 */
#include <dlfcn.h>
#include <fcntl.h>
#include <libproc.h>
#include <mach/mach.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>

kern_return_t mach_vm_read_overwrite(vm_map_t, uint64_t, uint64_t, uint64_t, uint64_t *);

enum { FRAMES = 40, IMAGES = 600 };

static struct { uint64_t base; char path[256]; } image[IMAGES];
static int images;

static int
get(task_t task, uint64_t at, void *to, size_t size)
{
	uint64_t got = 0;

	return (mach_vm_read_overwrite(task, at, size, (uintptr_t)to, &got) == KERN_SUCCESS && got == size);
}

static void
find_images(task_t task)
{
	struct task_dyld_info info;
	mach_msg_type_number_t count = TASK_DYLD_INFO_COUNT;
	struct { uint32_t version, count; uint64_t array, notification; uint8_t flags[8]; uint64_t loader; } all;
	struct { uint64_t base, path, date; } one;

	images = 0;
	if (task_info(task, TASK_DYLD_INFO, (task_info_t)&info, &count) != KERN_SUCCESS || !get(task, info.all_image_info_addr, &all, sizeof(all)))
		return;
	for (uint32_t i = 0; i < all.count && images < IMAGES; i++) {
		if (!get(task, all.array + i * sizeof(one), &one, sizeof(one)))
			break;
		image[images].base = one.base;
		image[images].path[0] = '\0';
		for (size_t n = sizeof(image[0].path); n >= 64 && !get(task, one.path, image[images].path, n); n /= 2)
			;
		image[images++].path[sizeof(image[0].path) - 1] = '\0';
	}
	if (images < IMAGES && all.loader != 0) {
		image[images].base = all.loader;
		strcpy(image[images++].path, "/usr/lib/dyld");
	}
}

static void
say(uint64_t pc)
{
	Dl_info known;
	int best = -1;

	for (int i = 0; i < images; i++)
		if (image[i].base <= pc && (best < 0 || image[i].base > image[best].base))
			best = i;
	if (best < 0) {
		printf(" 0x%llx", pc);
		return;
	}
	const char *name = strrchr(image[best].path, '/');
	name = name != NULL ? name + 1 : image[best].path;
	dlopen(image[best].path, RTLD_LAZY | RTLD_LOCAL);
	if (dladdr((void *)(uintptr_t)pc, &known) != 0 && (uint64_t)(uintptr_t)known.dli_fbase == image[best].base && known.dli_sname != NULL)
		printf(" %s`%s", name, known.dli_sname);
	else
		printf(" %s+0x%llx", name, pc - image[best].base);
}

static void
look(pid_t pid, long ms)
{
	task_t task;
	thread_act_array_t thread;
	mach_msg_type_number_t threads = 0;
	kern_return_t kr = task_for_pid(mach_task_self(), pid, &task);

	if (kr != KERN_SUCCESS) {
		printf("uvm-stacks: %d: %s\n", pid, mach_error_string(kr));
		return;
	}
	find_images(task);
	task_threads(task, &thread, &threads);
	for (mach_msg_type_number_t i = 0; i < threads; i++) {
		x86_thread_state64_t state;
		mach_msg_type_number_t count = x86_THREAD_STATE64_COUNT;
		uint64_t frame[2];
		if (thread_get_state(thread[i], x86_THREAD_STATE64, (thread_state_t)&state, &count) != KERN_SUCCESS)
			continue;
		printf("uvm-stacks: %ld ms, thread %u:", ms, i);
		say(state.__rip);
		if (get(task, state.__rsp, frame, 8))
			say(frame[0]);
		uint64_t at = state.__rbp;
		for (int n = 0; n < FRAMES && at != 0 && get(task, at, frame, sizeof(frame)) && frame[1] != 0; n++) {
			say(frame[1]);
			if (frame[0] <= at)
				break;
			at = frame[0];
		}
		char path[128] = "";
		uint16_t before = 0;
		if (get(task, state.__rip - 2, &before, sizeof(before)) && before == 0x050f)
			for (size_t size = sizeof(path); size >= 16 && !get(task, state.__rdi, path, size); size /= 2)
				path[0] = '\0';
		path[sizeof(path) - 1] = '\0';
		printf(path[0] == '/' ? " for %s\n" : "\n", path);
	}
}

static long
us_since(const struct timeval *from)
{
	struct timeval now;

	gettimeofday(&now, NULL);
	return ((now.tv_sec - from->tv_sec) * 1000000 + now.tv_usec - from->tv_usec);
}

static int
time_stat(uid_t user, const char *path, int times, useconds_t every)
{
	struct timeval from, call;
	struct stat st;
	long all = 0;

	gettimeofday(&from, NULL);
	if (setgid(user) != 0 || setuid(user) != 0)
		return (1);
	for (int i = 0; i < times; i++) {
		gettimeofday(&call, NULL);
		int failed = stat(path, &st);
		long us = us_since(&call);
		all += us;
		if (us > 2000)
			printf("uvm-stacks: %ld ms, user %u waited %ld us for %s%s\n", us_since(&from) / 1000, user, us, path, failed ? ", which failed" : "");
		fflush(stdout);
		usleep(every * 1000);
	}
	printf("uvm-stacks: user %u, %d times %s: %ld us\n", user, times, path, all);
	return (0);
}

int
main(int argc, char **argv)
{
	static pid_t pids[1024];
	struct timeval from, now;
	int console = open("/dev/console", O_WRONLY);

	if (argc < 4)
		return (2);
	if (console >= 0)
		dup2(console, 1);
	if (argc > 5 && strcmp(argv[1], "-stat") == 0)
		return (time_stat((uid_t)atoi(argv[2]), argv[3], atoi(argv[4]), (useconds_t)atoi(argv[5])));
	gettimeofday(&from, NULL);
	for (int i = 0; i < atoi(argv[2]); i++) {
		int n = proc_listpids(PROC_ALL_PIDS, 0, pids, sizeof(pids)) / (int)sizeof(pids[0]);
		gettimeofday(&now, NULL);
		for (int k = 0; k < n; k++) {
			char name[64] = "";
			if (pids[k] != 0 && pids[k] != getpid() && proc_name(pids[k], name, sizeof(name)) > 0 && strcmp(name, argv[1]) == 0)
				look(pids[k], (now.tv_sec - from.tv_sec) * 1000 + (now.tv_usec - from.tv_usec) / 1000);
		}
		fflush(stdout);
		usleep((useconds_t)atoi(argv[3]) * 1000);
	}
	return (0);
}
