/*
 * What the two uvm-start programs promise uvm alike: Intel's (uvm-start.c) and Apple silicon's (arm64-boot-test/src/start.m). Exit codes, the
 * lines of events, the VM's own number and the list of further disks. uvm's side of it is in Sources/UVMCore/DirectBoot.swift.
 */
#ifndef UVM_START_CONTRACT_H
#define UVM_START_CONTRACT_H

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>

enum {
	VM_POWERED_OFF = 0, VM_BAD_ARGUMENTS = 2, VM_RESTARTED = 10, VM_CRASHED = 11, VM_FAILED = 12, VM_NOT_RUN = 13, VM_FORCED_OFF = 14,
	VM_PORT_TAKEN = 15, VM_NO_NETWORK = 16,
};

#define VM_PID_FILE "uvm-vmm.pid"

static inline double
wall_clock(void)
{
	struct timeval tv;

	gettimeofday(&tv, NULL);
	return (tv.tv_sec + tv.tv_usec / 1e6);
}

/* One line of JSON to the descriptor that EVENTS_FD names; none without it (fd < 0). */
static inline void
event_started(int fd, int pid, const char *system_id)
{
	char line[256];

	if (fd < 0)
		return;
	snprintf(line, sizeof(line), "{\"event\":\"started\",\"pid\":%d,\"system_id\":\"%s\",\"time\":%.6f}\n", pid, system_id, wall_clock());
	(void)!write(fd, line, strlen(line));
}

static inline void
event_exited(int fd, int code, int signal_number)
{
	char line[256];

	if (fd < 0)
		return;
	snprintf(line, sizeof(line), "{\"event\":\"exited\",\"code\":%d,\"signal\":%d,\"time\":%.6f}\n", code, signal_number, wall_clock());
	(void)!write(fd, line, strlen(line));
}

/* The VM's own number, 32 hex digits, from the file system-id of the current folder, which is made if it isn't there. 0, or -1 if it can't be kept. */
static inline int
vm_system_id(char id[33])
{
	ssize_t n;
	int fd = open("system-id", O_RDONLY);

	n = fd < 0 ? -1 : read(fd, id, 32);
	if (fd >= 0)
		close(fd);
	if (n == 32) {
		id[32] = '\0';
		return (0);
	}
	for (int i = 0; i < 4; i++)
		snprintf(id + 8 * i, 9, "%08x", arc4random());
	if ((fd = open("system-id", O_WRONLY | O_CREAT | O_TRUNC, 0600)) < 0)
		return (-1);
	n = write(fd, id, 32);
	return (close(fd) == 0 && n == 32 ? 0 : -1);
}

/* DISKS=PATH[:ro],...: the next path of the list, which is cut into pieces, or NULL at its end. */
static inline char *
next_disk(char **list, int *read_only)
{
	char *one;

	while ((one = strsep(list, ", ")) != NULL) {
		size_t n = strlen(one);

		if (n == 0)
			continue;
		*read_only = n > 3 && strcmp(one + n - 3, ":ro") == 0;
		if (*read_only)
			one[n - 3] = '\0';
		return (one);
	}
	return (NULL);
}

#endif
