/*
 * uvm-mem MB: takes that much memory in 2 MB pages while the host still has them, and lends them to the VMs that ask (vmm_keeper.h).
 * A block goes back into the pool only when the process that had it is gone, with all its threads, and after it was cleared:
 * the next VM finds zeroes, as in memory that is new. Only root and the keeper's own user are served.
 */
#include <errno.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/event.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include <mach/mach_vm.h>
#include <servers/bootstrap.h>
#include <xhyve/vmm/vmm_keeper.h>

#define CLEARING (-1)

static struct block {
	uint8_t *at;
	mach_port_t entry;
	pid_t owner;
} *blocks;
static size_t nblocks;
static int exits;
static pid_t watched;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

static unsigned
ms(uint64_t since)
{
	return (unsigned)((clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - since) / 1000000);
}

static bool
take(struct block *b)
{
	mach_vm_address_t at = 0;
	mach_vm_size_t size = KEEPER_BLOCK;

	if (mach_vm_allocate(mach_task_self(), &at, size, VM_FLAGS_ANYWHERE | VM_FLAGS_SUPERPAGE_SIZE_2MB) != KERN_SUCCESS)
		return false;
	b->at = (uint8_t *)at;
	memset(b->at, 0, size);
	return mprotect(b->at, size, PROT_READ | PROT_WRITE | PROT_EXEC) == 0 &&
	    mach_make_memory_entry_64(mach_task_self(), &size, at, VM_PROT_ALL, &b->entry, MACH_PORT_NULL) == KERN_SUCCESS && size == KEEPER_BLOCK;
}

static void *
clear(void *unused)
{
	struct kevent e;

	(void)unused;
	for (;;) {
		uint64_t began;
		size_t n = 0;

		if (kevent(exits, NULL, 0, &e, 1, NULL) != 1)
			continue;
		began = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
		pthread_mutex_lock(&lock);
		watched = 0;
		for (size_t i = 0; i < nblocks; i++)
			if (blocks[i].owner == (pid_t)e.ident)
				blocks[i].owner = CLEARING;
		pthread_mutex_unlock(&lock);
		for (size_t i = 0; i < nblocks; i++) {
			bool dirty;

			pthread_mutex_lock(&lock);
			dirty = blocks[i].owner == CLEARING;
			pthread_mutex_unlock(&lock);
			if (!dirty)
				continue;
#ifndef TEST_LEAVES_DIRTY
			memset(blocks[i].at, 0, KEEPER_BLOCK);
#endif
			pthread_mutex_lock(&lock);
			blocks[i].owner = 0;
			pthread_mutex_unlock(&lock);
			n++;
		}
		printf("uvm-mem: %zu blocks back from %d, cleared in %u ms\n", n, (int)e.ident, ms(began));
	}
	return NULL;
}

static unsigned
lend(pid_t pid, struct keeper_answer *answer)
{
	struct kevent e;
	unsigned n = 0;

	EV_SET(&e, (uintptr_t)pid, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, NULL);
	pthread_mutex_lock(&lock);
	if (pid != watched && kevent(exits, &e, 1, NULL, 0, NULL) != 0) {
		pthread_mutex_unlock(&lock);
		return 0;
	}
	watched = pid;
	for (size_t i = 0; i < nblocks && n < KEEPER_MOST; i++)
		if (blocks[i].owner == 0) {
			blocks[i].owner = pid;
			answer->block[n++] = (mach_msg_port_descriptor_t){ .name = blocks[i].entry, .disposition = MACH_MSG_TYPE_COPY_SEND, .type = MACH_MSG_PORT_DESCRIPTOR };
		}
	pthread_mutex_unlock(&lock);
	return n;
}

int
main(int argc, char **argv)
{
	size_t most = argc == 2 ? strtoul(argv[1], NULL, 10) / 2 : 0;
	uint64_t began = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
	mach_port_t service = MACH_PORT_NULL;
	kern_return_t kr;
	pthread_t t;

	setvbuf(stdout, NULL, _IOLBF, 0);
	if (most == 0 || (blocks = calloc(most, sizeof(*blocks))) == NULL) {
		fprintf(stderr, "usage: uvm-mem MB\n");
		return 2;
	}
	while (nblocks < most && take(&blocks[nblocks]))
		nblocks++;
	printf("uvm-mem: %zu blocks of 2 MB in %u ms\n", nblocks, ms(began));
	if (nblocks == 0)
		return 1;
	kr = bootstrap_check_in(bootstrap_port, KEEPER_NAME, &service);
	if (kr != KERN_SUCCESS && mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &service) == KERN_SUCCESS &&
	    mach_port_insert_right(mach_task_self(), service, service, MACH_MSG_TYPE_MAKE_SEND) == KERN_SUCCESS)
		kr = bootstrap_register(bootstrap_port, KEEPER_NAME, service);
	if (kr != KERN_SUCCESS) {
		fprintf(stderr, "uvm-mem: no service %s: %s\n", KEEPER_NAME, bootstrap_strerror(kr));
		return 1;
	}
	if ((exits = kqueue()) < 0 || pthread_create(&t, NULL, clear, NULL) != 0) {
		perror("uvm-mem");
		return 1;
	}
	printf("uvm-mem: ready\n");
	for (;;) {
		struct {
			mach_msg_header_t header;
			mach_msg_audit_trailer_t trailer;
			uint8_t room[256];
		} ask = { 0 };
		struct keeper_answer answer = { 0 };
		unsigned n;
		uid_t who;

		kr = mach_msg(&ask.header, MACH_RCV_MSG | MACH_RCV_TRAILER_TYPE(MACH_MSG_TRAILER_FORMAT_0) | MACH_RCV_TRAILER_ELEMENTS(MACH_RCV_TRAILER_AUDIT),
		    0, sizeof(ask), service, MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL);
		if (kr != KERN_SUCCESS)
			continue;
		who = (uid_t)ask.trailer.msgh_audit.val[1];
		if (ask.header.msgh_id != KEEPER_ASK || ask.header.msgh_size != sizeof(ask.header) || ask.header.msgh_remote_port == MACH_PORT_NULL ||
		    (who != 0 && who != getuid())) {
			mach_msg_destroy(&ask.header);
			continue;
		}
		n = lend((pid_t)ask.trailer.msgh_audit.val[5], &answer);
		answer.header.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_MOVE_SEND_ONCE, 0) | (n != 0 ? MACH_MSGH_BITS_COMPLEX : 0);
		answer.header.msgh_size = n != 0 ? KEEPER_ANSWER(n) : sizeof(answer.header);
		answer.header.msgh_remote_port = ask.header.msgh_remote_port;
		answer.header.msgh_id = KEEPER_ASK + 1;
		answer.body.msgh_descriptor_count = n;
		if (mach_msg(&answer.header, MACH_SEND_MSG | MACH_SEND_TIMEOUT, answer.header.msgh_size, 0, MACH_PORT_NULL, 0, MACH_PORT_NULL) != KERN_SUCCESS)
			mach_msg_destroy(&answer.header);
	}
}
