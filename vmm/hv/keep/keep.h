/*
 * One process keeps a VM and its processors, and runs guest after guest in them (docs/kept-processors.md).
 *
 *   uvm-vmm-core   what callers start; with UVM_VMM_KEEP it hands its guest over (client.c)
 *   uvm-keeper     the process that stays (keeper.c)
 *   uvm-vmm-guest.so   the VMM as a library, a new copy for each guest (guest.c and the VMM's sources with UVM_KEPT)
 */
#pragma once
#include <dirent.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/uio.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <Hypervisor/hv.h>
#include <dispatch/dispatch.h>
#include <sys/event.h>
#else
#include <sys/epoll.h>
#include <sys/eventfd.h>
#include <sys/timerfd.h>
#endif

#define KEEP_CPUS 64
#define KEEP_FDS 900	/* a guest's files are below, the keeper's from here on */
#define KEEP_WAKE SIGURG	/* ends a wait of a guest's thread */

/* The C library's own calls; the guest's library has its own under the same names, which keep count. */
#define KEEP_REAL(X) \
	X(malloc) X(calloc) X(realloc) X(free) X(exit) X(_exit) X(pthread_create) X(pthread_exit) X(pthread_join) \
	X(pthread_detach) X(pthread_cond_wait) X(pthread_cond_timedwait) X(open) X(openat) X(close) X(dup) X(dup2) X(fcntl) \
	X(socket) X(accept) X(pipe) X(fopen) X(fclose) X(opendir) X(fdopendir) X(closedir) X(mmap) X(munmap) X(getpid) \
	X(signal) X(sigaction) X(poll) X(select) X(usleep) X(nanosleep) X(read) X(readv) X(recv) KEEP_REAL_OS(X)
#ifdef __APPLE__
#define KEEP_REAL_OS(X) X(pthread_cond_timedwait_relative_np) X(kqueue) X(kevent) X(dispatch_queue_create) X(hv_vm_map) X(hv_vm_unmap)
#else
#define KEEP_REAL_OS(X) X(pthread_cond_clockwait) X(epoll_create1) X(epoll_wait) X(eventfd) X(timerfd_create)
#endif

struct keep_real {
#define X(name) __typeof__(name) *name;
	KEEP_REAL(X)
#undef X
};

/* What the keeper gives a guest's library. */
struct keep {
	uint32_t size;
	struct keep_real real;
	pid_t client;			/* the process that callers know */
	void *vm, *cpu[KEEP_CPUS];	/* what vmm/intel/vmx.c or linux/kvm.c remember of the VM and of each processor; NULL: not made yet */
	bool (*cpu_run)(int cpu, void *(*run)(void *), void *arg);	/* on the thread that the processor belongs to */
	void (*cpu_leave)(void) __attribute__((noreturn));	/* on such a thread: the guest is done with it */
	int (*cpus_busy)(void);
	void (*cpus_wake)(void);
	void (*over)(int code);		/* the guest has ended */
};

/* What the library gives the keeper. */
struct keep_guest {
	uint32_t size;
	bool (*start)(struct keep *k, int argc, char **argv);
	int (*signal)(int sig);		/* 0: taken, otherwise the signal that ends the guest */
	const char *(*end)(int ms);	/* NULL, or what is left of the guest after that time */
};
#define KEEP_GUEST "uvm_keep_guest"

/* What the client says: this, then the texts one after the other, each with its 0: key, folder, arguments, environment. The open files come with it. */
struct keep_hello {
	uint32_t magic, bytes;
	int32_t pid;
	uint32_t mask, argc, envc, files;
	int32_t number[64];
};
#define KEEP_MAGIC 0x75766d6bu
/* What the keeper says: taken, or not; later how it ended: an exit status, or 256 + the signal that would have ended the process. */
enum { KEEP_NO, KEEP_TAKEN };

/* client.c, in uvm-vmm-core: comes back when the guest has to run in this process. */
void uvm_keep_client(int argc, char **argv);

/* guest.c, for the VMM's sources with UVM_KEPT. */
extern struct keep *uvm_keep;
int uvm_keep_cpu(int cpu, void *(*run)(void *), void *arg);
int uvm_keep_file(int fd);	/* stays when the guest is over */
int uvm_keep_opened(int fd);	/* goes then, for one that didn't come from a call that counts */
/* hyperkit.c */
int uvm_main(int argc, char **argv);
void uvm_stop_cpus(void);
/* linux/kvm.c */
void uvm_keep_unmap(void);
/* linux/compat.c */
bool uvm_keep_sigterm(void);
