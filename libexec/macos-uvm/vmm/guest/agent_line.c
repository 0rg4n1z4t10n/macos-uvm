/* A byte stream in each direction over a small disk whose file the host reads and writes too, for a guest that has a disk
 * driver but no vsock, and no driver for a serial port either (macOS up to 10.15). It carries a mux link.
 *
 * Block 0 begins with MAGIC, block 1 is the host's and block 2 ours: two little-endian 64-bit counts, of all bytes that
 * side has ever written and has ever taken. Two rings of RING bytes follow, the first to the guest. Each side writes its
 * bytes first and its count after them, and never more than RING bytes ahead of what the other side has taken. The counts
 * stay on the disk, so either end can be started again. ci/uvmctl.py (DiskLine) is the other end. */
#include "agent_int.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#define MAGIC "uvm-line 1\n"
#define BLOCK 4096u
#define RING (256u << 10)
#define TO_GUEST (64u << 10)
#define TO_HOST (TO_GUEST + RING)
#define MAX_DISKS 32
/* How often the host's count is read: after bytes went either way, and once nothing has for BUSY_NS. */
#define BUSY_MS 1
#define IDLE_MS 4
#define BUSY_NS 2000000000ull

struct counts {
	uint64_t put, got;
};

struct line {
	int disk, sock;
	struct counts ours;
	uint8_t head[BLOCK], in[RING], out[RING];
};

static int read_counts(struct line *l, unsigned block, struct counts *c)
{
	if (pread(l->disk, l->head, BLOCK, block * BLOCK) != BLOCK)
		return -1;
	memcpy(c, l->head, sizeof(*c));
	return 0;
}

static int write_counts(struct line *l)
{
	memset(l->head, 0, BLOCK);
	memcpy(l->head, &l->ours, sizeof(l->ours));
	return pwrite(l->disk, l->head, BLOCK, 2 * BLOCK) == BLOCK ? 0 : -1;
}

/* Whole blocks around the N bytes from AT on, which don't go over the ring's end. */
static int blocks(struct line *l, int out, uint32_t at, size_t n)
{
	uint32_t from = at & ~(BLOCK - 1);
	size_t len = ((at + n + BLOCK - 1) & ~(size_t)(BLOCK - 1)) - from;
	ssize_t r = out ? pwrite(l->disk, l->out + from, len, TO_HOST + from) : pread(l->disk, l->in + from, len, TO_GUEST + from);
	return r == (ssize_t)len ? 0 : -1;
}

/* 1: bytes went this way, 0: none, -1: this end or the disk is gone. */
static int to_host(struct line *l, uint64_t host_got)
{
	uint64_t used = l->ours.put - host_got;
	uint32_t at = l->ours.put % RING;
	size_t room = used < RING ? RING - used : 0;
	if (room > RING - at)
		room = RING - at;
	if (!room)
		return 0;
	ssize_t r = read(l->sock, l->out + at, room);
	if (r <= 0)
		return r < 0 && (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) ? 0 : -1;
	if (blocks(l, 1, at, (size_t)r))
		return -1;
	l->ours.put += (uint64_t)r;
	return write_counts(l) ? -1 : 1;
}

static int to_guest(struct line *l, uint64_t host_put)
{
	uint64_t ready = host_put - l->ours.got;
	uint32_t at = l->ours.got % RING;
	if (!ready || ready > RING)
		return ready ? -1 : 0;
	if (ready > RING - at)
		ready = RING - at;
	if (blocks(l, 0, at, (size_t)ready))
		return -1;
	ssize_t r = write(l->sock, l->in + at, (size_t)ready);
	if (r < 0)
		return errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR || errno == ENOBUFS ? 0 : -1;
	l->ours.got += (uint64_t)r;
	return write_counts(l) ? -1 : 1;
}

static void *line_thread(void *arg)
{
	struct line *l = arg;
	struct counts host;
	uint64_t last = now_ns();
	for (;;) {
		int in, out;
		if (read_counts(l, 1, &host) || (in = to_guest(l, host.put)) < 0 || (out = to_host(l, host.got)) < 0)
			break;
		uint64_t now = now_ns();
		if (in || out) {
			last = now;
			continue;
		}
		/* A full ring empties without a word to us. */
		struct pollfd p = { l->ours.put - host.got < RING ? l->sock : -1, POLLIN, 0 };
		poll(&p, 1, now - last < BUSY_NS ? BUSY_MS : IDLE_MS);
	}
	agent_log("mux: the line ended: %s", strerror(errno));
	close(l->sock);
	close(l->disk);
	free(l);
	return NULL;
}

static int open_line(const char *path)
{
	uint8_t head[BLOCK];
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return -1;
	int ours = pread(fd, head, sizeof(head), 0) == (ssize_t)sizeof(head) && !memcmp(head, MAGIC, sizeof(MAGIC) - 1);
	close(fd);
	if (!ours) {
		errno = ENXIO;
		return -1;
	}
	return open(path, O_RDWR | O_CLOEXEC);
}

int line_open(const char *path)
{
	int disk = -1, pair[2], room = 256 << 10;
	char name[32];
	if (strcmp(path, "disk"))
		disk = open_line(path);
	else
		for (int i = 0; disk < 0 && i < MAX_DISKS; i++) {
			snprintf(name, sizeof(name), "/dev/rdisk%d", i);
			disk = open_line(name);
		}
	if (disk < 0)
		return -1;
	struct line *l = malloc(sizeof(*l));
	if (l)
		l->disk = disk;
	if (!l || read_counts(l, 2, &l->ours) || pread(disk, l->out, RING, TO_HOST) != RING || socketpair(AF_UNIX, SOCK_STREAM, 0, pair)) {
		free(l);
		close(disk);
		return -1;
	}
	l->sock = pair[1];
	for (int i = 0; i < 2; i++) {
		set_cloexec(pair[i]);
		setsockopt(pair[i], SOL_SOCKET, SO_SNDBUF, &room, sizeof(room));
		set_flag(pair[i], 1);
	}
	if (start_thread(NULL, line_thread, l)) {
		close(pair[0]);
		close(pair[1]);
		close(disk);
		free(l);
		return -1;
	}
	return pair[0];
}
