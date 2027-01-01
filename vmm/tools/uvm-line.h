/*
 * The agent of a guest without vsock (macOS up to 10.15), behind the same sockets as that of a guest with it. The guest's end is
 * guest/agent_line.c (a byte stream each way in a small file that is a disk of the guest's) under guest/agent_mux.c (several
 * connections in one stream). This is the host's end of both, for uvm-start: DIR/connect takes "CID.PORT\n" and then the
 * agent's frames, as the VMM's virtio-sock does, for the agent's port only, and the agent's ready line goes to
 * DIR/00000002.00001b9f. So a program that knows vsock's sockets needs to know nothing of the line.
 */
#include <sys/socket.h>
#include <sys/un.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define LINE_MAGIC	"uvm-line 1\n"
#define LINE_BLOCK	4096
#define LINE_RING	(256 << 10)
#define LINE_TO_GUEST	(64 << 10)
#define LINE_TO_HOST	(LINE_TO_GUEST + LINE_RING)
#define LINE_SIZE	(1 << 20)

#define MUX_HEAD	11		/* fe c1, a stream's number, a frame's type and length */
#define MUX_WINDOW	(256 << 10)	/* what a stream may have on the way to its command */
#define MUX_PAYLOAD	(64 << 10)
#define LINE_CONNS	200		/* the agent takes 256 */
#define LINE_FULL	(64 << 20)	/* a reader so far behind stops the line, and with it everybody */
#define AGENT_PORT	7070
#define READY_FILE	"00000002.00001b9f"

enum { MUX_REQUEST = 1, MUX_STDIN, MUX_STDIN_CLOSE, MUX_RESPONSE = 10, MUX_ACK, MUX_CLOSE };

struct line_bytes {
	uint8_t	*b;
	size_t	 at, len, cap;
};

struct line_conn {
	int	 fd;		/* -1: free */
	uint32_t id;		/* 0 until it has said which port it wants */
	int	 over;		/* the agent is done with it; what is left to read goes out first */
	int64_t	 unacked;
	struct line_bytes in, out;
};

struct line_bridge {
	const char *dir;
	int	 disk, listener, linked, tries;
	uint64_t put, got;
	uint32_t next_id;
	double	 asked;
	char	 hello[512];
	struct line_bytes to_guest, from_guest;
	struct line_conn conns[LINE_CONNS];
};

static double
line_now(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return ((double)t.tv_sec + (double)t.tv_nsec / 1e9);
}

static uint8_t *
bytes_room(struct line_bytes *q, size_t n)
{
	if (q->at > 0 && (q->at == q->len || q->len + n > q->cap)) {
		memmove(q->b, q->b + q->at, q->len - q->at);
		q->len -= q->at;
		q->at = 0;
	}
	if (q->len + n > q->cap) {
		size_t cap = q->cap != 0 ? q->cap : 4096;

		while (cap < q->len + n)
			cap *= 2;
		if ((q->b = realloc(q->b, cap)) == NULL) {
			perror("uvm-start: the line");
			_exit(1);
		}
		q->cap = cap;
	}
	return (q->b + q->len);
}

static void
bytes_add(struct line_bytes *q, const void *p, size_t n)
{
	if (n > 0)
		memcpy(bytes_room(q, n), p, n);
	q->len += n;
}

static size_t
bytes_left(const struct line_bytes *q)
{
	return (q->len - q->at);
}

static void
put32(uint8_t *p, uint32_t v)
{
	p[0] = (uint8_t)(v >> 24);
	p[1] = (uint8_t)(v >> 16);
	p[2] = (uint8_t)(v >> 8);
	p[3] = (uint8_t)v;
}

static uint32_t
get32(const uint8_t *p)
{
	return ((uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]);
}

static void
line_frame(struct line_bridge *l, uint32_t id, int type, const uint8_t *p, size_t n)
{
	uint8_t head[MUX_HEAD] = {0xfe, 0xc1};

	put32(head + 2, id);
	head[6] = (uint8_t)type;
	put32(head + 7, (uint32_t)n);
	bytes_add(&l->to_guest, head, sizeof(head));
	bytes_add(&l->to_guest, p, n);
}

static void
line_drop(struct line_bridge *l, struct line_conn *c)
{
	if (c->id != 0 && !c->over && l->linked)
		line_frame(l, c->id, MUX_CLOSE, NULL, 0);
	close(c->fd);
	free(c->in.b);
	free(c->out.b);
	memset(c, 0, sizeof(*c));
	c->fd = -1;
}

static void
line_drop_all(struct line_bridge *l)
{
	for (int i = 0; i < LINE_CONNS; i++)
		if (l->conns[i].fd >= 0 && l->conns[i].id != 0)
			line_drop(l, &l->conns[i]);
}

static int
line_address(struct sockaddr_un *a, const char *dir, const char *name)
{
	memset(a, 0, sizeof(*a));
	a->sun_family = AF_UNIX;
	return ((size_t)snprintf(a->sun_path, sizeof(a->sun_path), "%s/%s", dir, name) < sizeof(a->sun_path) ? 0 : -1);
}

/* To whoever waits for the ready line, as the guest's own connection does where there is vsock. */
static void
line_ready(struct line_bridge *l)
{
	struct sockaddr_un a;
	int fd = socket(AF_UNIX, SOCK_STREAM, 0);

	if (fd >= 0 && line_address(&a, l->dir, READY_FILE) == 0 && connect(fd, (struct sockaddr *)&a, sizeof(a)) == 0) {
		(void)!write(fd, l->hello, strlen(l->hello));
		(void)!write(fd, "\n", 1);
	}
	if (fd >= 0)
		close(fd);
}

/* Closes what an earlier host left open. The agent may still wait for the rest of a frame that it began; zeros end that one. */
static void
line_link(struct line_bridge *l)
{
	static const uint8_t zeros[MUX_PAYLOAD];

	if (l->tries >= 2)
		bytes_add(&l->to_guest, zeros, l->tries % 4 == 3 ? sizeof(zeros) : 4200);
	l->tries++;
	l->asked = line_now();
	line_frame(l, 0, MUX_CLOSE, NULL, 0);
}

static void
line_deliver(struct line_bridge *l, uint32_t id, int type, const uint8_t *p, size_t n)
{
	struct line_conn *c = NULL;

	if (id == 0) {
		if (type == MUX_CLOSE && !l->linked) {
			l->linked = 1;
			line_ready(l);
		} else if (type == MUX_RESPONSE) {	/* the agent has opened the disk, perhaps again */
			snprintf(l->hello, sizeof(l->hello), "%.*s", (int)n, (const char *)p);
			l->linked = l->tries = 0;
			line_drop_all(l);
			line_link(l);
		} else if (type != MUX_CLOSE) {
			line_drop_all(l);
		}
		return;
	}
	for (int i = 0; i < LINE_CONNS && c == NULL; i++)
		if (l->conns[i].fd >= 0 && l->conns[i].id == id && !l->conns[i].over)
			c = &l->conns[i];
	if (c == NULL)
		return;
	if (type == MUX_CLOSE) {
		c->over = 1;
	} else if (type == MUX_ACK) {
		if (n == 4)
			c->unacked -= get32(p);
	} else {
		uint8_t head[5] = {(uint8_t)type};

		put32(head + 1, (uint32_t)n);
		bytes_add(&c->out, head, sizeof(head));
		bytes_add(&c->out, p, n);
	}
}

static void
line_parse(struct line_bridge *l)
{
	struct line_bytes *q = &l->from_guest;

	while (bytes_left(q) >= MUX_HEAD) {
		const uint8_t *p = q->b + q->at;
		uint32_t n = get32(p + 7);

		if (p[0] != 0xfe || p[1] != 0xc1 || p[6] < MUX_REQUEST || p[6] > MUX_CLOSE || n > MUX_PAYLOAD) {
			q->at++;
			continue;
		}
		if (bytes_left(q) < MUX_HEAD + n)
			break;
		line_deliver(l, get32(p + 2), p[6], p + MUX_HEAD, n);
		q->at += MUX_HEAD + n;
	}
}

/* Whole frames of a connection's go to the guest while its command keeps up. */
static int
line_take(struct line_bridge *l, struct line_conn *c)
{
	struct line_bytes *q = &c->in;

	if (c->id == 0) {
		char say[19];
		unsigned cid, port;

		if (bytes_left(q) < 18)
			return (0);
		memcpy(say, q->b + q->at, 18);
		say[18] = '\0';
		if (sscanf(say, "%8x.%8x", &cid, &port) != 2 || say[17] != '\n' || port != AGENT_PORT)
			return (-1);
		q->at += 18;
		l->next_id = l->next_id % 0x7fffffff + 1;
		c->id = l->next_id;
	}
	while (l->linked && bytes_left(q) >= 5 && c->unacked < MUX_WINDOW - MUX_PAYLOAD) {
		uint8_t *p = q->b + q->at;
		uint32_t n = get32(p + 1), part = n;

		if (p[0] == MUX_STDIN) {	/* in pieces, as they come */
			part = bytes_left(q) - 5 < n ? (uint32_t)(bytes_left(q) - 5) : n;
			if (part > MUX_PAYLOAD / 2)
				part = MUX_PAYLOAD / 2;
			if (part == 0 && n != 0)
				break;
			c->unacked += part;
		} else if (n > MUX_WINDOW) {
			return (-1);
		} else if (bytes_left(q) < 5 + (size_t)n) {
			break;
		}
		line_frame(l, c->id, p[0], p + 5, part);
		q->at += part;
		if (part == n) {
			q->at += 5;
		} else {
			q->b[q->at] = MUX_STDIN;
			put32(q->b + q->at + 1, n - part);
		}
	}
	return (0);
}

static void
line_accept(struct line_bridge *l)
{
	int fd = accept(l->listener, NULL, NULL);

	if (fd < 0)
		return;
	fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
	fcntl(fd, F_SETFD, FD_CLOEXEC);
	for (int i = 0; i < LINE_CONNS; i++)
		if (l->conns[i].fd < 0) {
			l->conns[i].fd = fd;
			return;
		}
	close(fd);
}

/* The guest's end of the disk: 1 if bytes went either way. */
static int
line_exchange(struct line_bridge *l)
{
	uint64_t theirs[2], ours[2];
	int moved = 0;
	size_t n;

	if (pread(l->disk, theirs, sizeof(theirs), 2 * LINE_BLOCK) != sizeof(theirs) || theirs[0] < l->got || theirs[0] - l->got > LINE_RING ||
	    theirs[1] > l->put || l->put - theirs[1] > LINE_RING)
		return (0);
	size_t most = 0;
	for (int i = 0; i < LINE_CONNS; i++)
		if (l->conns[i].fd >= 0 && bytes_left(&l->conns[i].out) > most)
			most = bytes_left(&l->conns[i].out);
	while (most < LINE_FULL && theirs[0] != l->got) {
		size_t at = l->got % LINE_RING;

		n = theirs[0] - l->got < LINE_RING - at ? (size_t)(theirs[0] - l->got) : LINE_RING - at;
		if (pread(l->disk, bytes_room(&l->from_guest, n), n, (off_t)(LINE_TO_HOST + at)) != (ssize_t)n)
			break;
		l->from_guest.len += n;
		l->got += n;
		moved = 1;
	}
	/* Nothing goes out before the agent has spoken: until then the counts may be those of a VM before. */
	while (theirs[0] != 0 && bytes_left(&l->to_guest) != 0 && l->put - theirs[1] < LINE_RING) {
		size_t at = l->put % LINE_RING;

		n = bytes_left(&l->to_guest);
		if (n > LINE_RING - (l->put - theirs[1]))
			n = LINE_RING - (size_t)(l->put - theirs[1]);
		if (n > LINE_RING - at)
			n = LINE_RING - at;
		if (pwrite(l->disk, l->to_guest.b + l->to_guest.at, n, (off_t)(LINE_TO_GUEST + at)) != (ssize_t)n)
			break;
		l->to_guest.at += n;
		l->put += n;
		moved = 1;
	}
	if (moved) {
		ours[0] = l->put;
		ours[1] = l->got;
		(void)!pwrite(l->disk, ours, sizeof(ours), LINE_BLOCK);
	}
	return (moved);
}

/* DIR/line.img anew, with a table of partitions behind the magic: one, of the kind Apple_Boot, which macOS neither mounts nor shows. Of a disk that
 * holds nothing it knows, a desktop would ask what to do with it. */
static int
line_make(const char *dir)
{
	const uint32_t from = LINE_BLOCK / 512, count = LINE_SIZE / 512 - from;
	uint8_t first[512] = LINE_MAGIC, kind[] = {0, 254, 255, 255, 0xab, 254, 255, 255};
	char path[1200], with[1200];
	int fd;

	snprintf(path, sizeof(path), "%s/line.img", dir);
	snprintf(with, sizeof(with), "%s/line.new", dir);
	unlink(with);
	if ((fd = open(with, O_RDWR | O_CREAT | O_EXCL, 0600)) < 0)
		return (-1);
	memcpy(first + 446, kind, sizeof(kind));
	for (int i = 0; i < 4; i++)
		first[454 + i] = (uint8_t)(from >> 8 * i), first[458 + i] = (uint8_t)(count >> 8 * i);
	first[510] = 0x55, first[511] = 0xaa;
	int bad = write(fd, first, sizeof(first)) != (ssize_t)sizeof(first) || ftruncate(fd, LINE_SIZE) != 0;
	close(fd);
	return (bad || rename(with, path) != 0 ? -1 : 0);
}

/* The sockets in DIR for the guest on DIR/line.img, until the process VMM is gone. */
static int
line_serve(const char *dir, pid_t vmm)
{
	static struct line_bridge l;
	struct pollfd p[LINE_CONNS + 1];
	struct sockaddr_un a;
	struct stat mine = {0}, there;
	char path[1200];
	double last = line_now(), looked = last;

	signal(SIGPIPE, SIG_IGN);
	l.dir = dir;
	l.next_id = (uint32_t)getpid() << 8 & 0x3fffffff;
	for (int i = 0; i < LINE_CONNS; i++)
		l.conns[i].fd = -1;
	snprintf(path, sizeof(path), "%s/line.img", dir);
	if ((l.disk = open(path, O_RDWR | O_CLOEXEC)) < 0 || line_address(&a, dir, "connect") != 0) {
		perror(path);
		return (1);
	}
	unlink(a.sun_path);
	l.listener = socket(AF_UNIX, SOCK_STREAM, 0);
	if (l.listener < 0 || bind(l.listener, (struct sockaddr *)&a, sizeof(a)) != 0 || listen(l.listener, 64) != 0) {
		perror(a.sun_path);
		return (1);
	}
	fcntl(l.listener, F_SETFL, O_NONBLOCK);
	fcntl(l.listener, F_SETFD, FD_CLOEXEC);
	chmod(a.sun_path, 0600);
	stat(a.sun_path, &mine);

	for (;;) {
		double t = line_now();
		int moved = line_exchange(&l), n = 1;

		if (moved) {
			last = t;
			line_parse(&l);
		}
		if (!l.linked && l.tries > 0 && t - l.asked > 0.5)
			line_link(&l);
		if (t - looked > 0.5) {
			looked = t;
			if (kill(vmm, 0) != 0 && errno == ESRCH)
				break;
		}
		p[0] = (struct pollfd){.fd = l.listener, .events = POLLIN};
		for (int i = 0; i < LINE_CONNS; i++) {
			struct line_conn *c = &l.conns[i];

			if (c->fd < 0)
				continue;
			while (bytes_left(&c->out) != 0) {
				ssize_t w = write(c->fd, c->out.b + c->out.at, bytes_left(&c->out));

				if (w <= 0) {
					if (w < 0 && errno != EAGAIN && errno != EINTR)
						c->out.at = c->out.len;
					break;
				}
				c->out.at += (size_t)w;
			}
			if ((c->over && bytes_left(&c->out) == 0) || line_take(&l, c) != 0) {
				line_drop(&l, c);
				continue;
			}
			p[n++] = (struct pollfd){.fd = c->fd, .events = (short)((!c->over && bytes_left(&c->in) < MUX_WINDOW ? POLLIN : 0) |
			    (bytes_left(&c->out) != 0 ? POLLOUT : 0))};
		}
		/* The guest can't wake us. It looks every 1 ms while there is traffic and every 4 ms otherwise. */
		if (poll(p, (nfds_t)n, bytes_left(&l.to_guest) != 0 && moved ? 0 : t - last < 2 ? 1 : 4) <= 0)
			continue;
		for (int k = 1; k < n; k++) {
			struct line_conn *c = NULL;

			if ((p[k].revents & (POLLIN | POLLHUP | POLLERR)) == 0)
				continue;
			for (int i = 0; i < LINE_CONNS && c == NULL; i++)
				if (l.conns[i].fd == p[k].fd)
					c = &l.conns[i];
			if (c == NULL)
				continue;
			ssize_t r = read(c->fd, bytes_room(&c->in, 64 << 10), 64 << 10);

			if (r > 0) {
				c->in.len += (size_t)r;
				last = t;
				if (line_take(&l, c) != 0)
					line_drop(&l, c);
			} else if (r == 0 || (errno != EAGAIN && errno != EINTR)) {
				line_drop(&l, c);
			}
		}
		if (p[0].revents != 0)
			line_accept(&l);
	}
	/* A start after this one may have put its own there. */
	if (stat(a.sun_path, &there) == 0 && there.st_ino == mine.st_ino)
		unlink(a.sun_path);
	return (0);
}
