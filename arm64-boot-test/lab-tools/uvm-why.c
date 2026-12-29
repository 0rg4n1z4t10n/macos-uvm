/* uvm-why SECONDS PROGRAM [ARGS]: starts a program with our own exception port and says where it falls, with names. For systems without crash reports, as recovery is.
 * zig cc -target aarch64-macos.11.0 -O1 -o uvm-why uvm-why.c, then sign it. */
#include <dlfcn.h>
#include <mach/mach.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern char **environ;
extern const char *dyld_image_path_containing_address(const void *);
int posix_spawnattr_setexceptionports_np(posix_spawnattr_t *, exception_mask_t, mach_port_t, exception_behavior_t, thread_state_flavor_t);

typedef struct {
	mach_msg_header_t h;
	mach_msg_body_t b;
	mach_msg_port_descriptor_t thread, task;
	NDR_record_t ndr;
	exception_type_t what;
	mach_msg_type_number_t n;
	int64_t code[2];
	char rest[512];
} __attribute__((packed, aligned(4))) Raised;

static void name(uint64_t a) {
	a &= 0x7fffffffffull;
	const char *path = dyld_image_path_containing_address((void *)a);
	Dl_info i = {0};
	if (path) dlopen(path, RTLD_LAZY | RTLD_NOLOAD) ?: dlopen(path, RTLD_LAZY);
	if (path && dladdr((void *)a, &i) && i.dli_sname) printf("  %s  %s + %llu\n", strrchr(path, '/') + 1, i.dli_sname, a - (uint64_t)i.dli_saddr);
	else printf("  %s  %llx\n", path ? path : "?", a);
}

static void words(task_t t, uint64_t a) {
	char s[400] = {0};
	mach_vm_size_t got = 0;
	extern kern_return_t mach_vm_read_overwrite(vm_map_t, mach_vm_address_t, mach_vm_size_t, mach_vm_address_t, mach_vm_size_t *);
	if (a < 0x100000000ull || mach_vm_read_overwrite(t, a & 0x7fffffffffull, 300, (mach_vm_address_t)s, &got)) return;
	int k = 0;
	while (s[k] >= 32 && s[k] < 127) k++;
	if (k > 5) printf("  says: %.300s\n", s);
}

int main(int c, char **v) {
	/* The watcher is a child, so that a job of launchd stays the process that launchd started. */
	pid_t p = getpid();
	int ready[2];
	char x;
	const mach_port_name_t there = 0x77703;
	if (c < 3 || pipe(ready)) return 2;
	setvbuf(stdout, NULL, _IOLBF, 0);
	if (fork()) {
		posix_spawnattr_t how;
		posix_spawnattr_init(&how);
		posix_spawnattr_setflags(&how, POSIX_SPAWN_SETEXEC);
		if (read(ready[0], &x, 1) != 1 || x) return 3;
		posix_spawnattr_setexceptionports_np(&how, EXC_MASK_BREAKPOINT | EXC_MASK_BAD_ACCESS | EXC_MASK_BAD_INSTRUCTION, there, EXCEPTION_DEFAULT | MACH_EXCEPTION_CODES, 0);
		return posix_spawn(NULL, v[2], NULL, &how, v + 2, environ);
	}
	mach_port_t port, task;
	mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &port);
	mach_port_insert_right(mach_task_self(), port, port, MACH_MSG_TYPE_MAKE_SEND);
	kern_return_t k = task_for_pid(mach_task_self(), p, &task);
	if (!k) k = mach_port_insert_right(task, there, port, MACH_MSG_TYPE_COPY_SEND);
	if (k) printf("watching: %x\n", k);
	x = k != 0;
	write(ready[1], &x, 1);
	if (x) return 1;
	Raised r;
	memset(&r, 0, sizeof r);
	k = mach_msg(&r.h, MACH_RCV_MSG | MACH_RCV_TIMEOUT, 0, sizeof r, port, atoi(v[1]) * 1000, 0);
	if (k) return printf("no fault in %s s (%x)\n", v[1], k), kill(p, 9), 0;
	arm_thread_state64_t s;
	mach_msg_type_number_t n = ARM_THREAD_STATE64_COUNT;
	k = thread_get_state(r.thread.name, ARM_THREAD_STATE64, (thread_state_t)&s, &n);
	printf("fault %d, codes %llx %llx, state %x\n", r.what, r.code[0], r.code[1], k);
	if (!k) {
		uint64_t *x = (uint64_t *)&s, fp = x[29] & 0x7fffffffffull;
		name(x[32]), name(x[30]);
		for (int i = 0; i < 26 && fp; i++) {
			uint64_t f[2];
			mach_vm_size_t got;
			extern kern_return_t mach_vm_read_overwrite(vm_map_t, mach_vm_address_t, mach_vm_size_t, mach_vm_address_t, mach_vm_size_t *);
			if (mach_vm_read_overwrite(r.task.name, fp, 16, (mach_vm_address_t)f, &got)) break;
			name(f[1]), fp = f[0] & 0x7fffffffffull;
		}
		for (int i = 0; i < 28; i++) words(r.task.name, x[i]);
	}
	/* The kernel waits for an answer. Killing the program instead made the kernel itself fall, macOS 27.3.1. */
	struct { mach_msg_header_t h; NDR_record_t ndr; kern_return_t said; } no = {{MACH_MSGH_BITS(MACH_MSGH_BITS_REMOTE(r.h.msgh_bits), 0), sizeof no, r.h.msgh_remote_port, 0, 0, r.h.msgh_id + 100}, r.ndr, KERN_FAILURE};
	mach_msg(&no.h, MACH_SEND_MSG, sizeof no, 0, 0, 0, 0);
	sleep(1);
	return 0;
}
