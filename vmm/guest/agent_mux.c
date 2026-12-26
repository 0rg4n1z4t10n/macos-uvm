#include "agent_int.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <termios.h>
#include <unistd.h>

/* A link frame is MAGIC, a big-endian stream id, and a normal frame. Neither
 * magic byte occurs in UTF-8 text, so console output can't be taken for one.
 *
 * Any non-zero id not in use opens a stream with a request frame; from then on
 * it is a connection of its own. F_CLOSE ends it: from the host it is what
 * closing a connection is (a running command is killed); from the agent it is
 * the last frame of the stream, after which the id may be used again.
 *
 * Stream 0 is the link itself. The agent sends a response frame with its ready
 * JSON when it opens the device. F_CLOSE from the host closes every stream and
 * is answered with F_CLOSE, after which every id is free; a host starts with it.
 * An error frame says that the agent lost its place in the input: since the
 * bytes lost could have been any stream's, it has closed them all likewise.
 *
 * Flow control: the agent never stops reading the link, so a host may have at
 * most WINDOW bytes of F_STDIN payload unacknowledged per stream. F_ACK carries
 * a 4-byte count of bytes the command has taken. A stream that is sent far more
 * than that is closed with an error. The other way there is no window: the host
 * must keep reading. Output is cut into CHUNK-byte frames so that streams take
 * turns. */
#define MAGIC0 0xfe
#define MAGIC1 0xc1
#define LINK_HDR (2 + 4 + FRAME_HDR)
#define CHUNK 4096
#define WINDOW (256 * 1024)
#define QUEUE_MAX (4 * WINDOW)
#define PAYLOAD_MAX (64 * 1024)
#define MAX_STREAMS 256

struct mux_stream {
	struct mux_stream *next;
	struct mux *mux;
	uint32_t id;
	unsigned session;	/* the opening of the device it belongs to */
	int fd;			/* our end; the other is the operation's connection */
	int finished;		/* the operation is over; the id is free */
	int closed;		/* by the host, or with the link */
	uint8_t *q;
	size_t qlen;
};

struct mux {
	const char *path;
	pthread_mutex_t write_lock;
	pthread_mutex_t lock;	/* dev, session, and the streams' flags; may be taken inside write_lock */
	int dev;
	unsigned session;
	struct mux_stream *streams;	/* only the link's thread changes the list */
	int count;
};

static int dev_write(int fd, const uint8_t *p, size_t n)
{
	while (n) {
		ssize_t r = write(fd, p, n);
		if (r > 0) {
			p += r;
			n -= (size_t)r;
		} else if (r < 0 && errno == EAGAIN) {
			struct pollfd pfd = { fd, POLLOUT, 0 };
			if (poll(&pfd, 1, 1000) > 0 && !(pfd.revents & POLLOUT))
				return -1;
		} else if (!(r < 0 && errno == EINTR)) {
			return -1;
		}
	}
	return 0;
}

/* s is NULL for stream 0. */
static int link_send(struct mux *m, struct mux_stream *s, int type, const void *data, size_t len)
{
	const uint8_t *p = data;
	uint8_t b[LINK_HDR + CHUNK];
	int splits = type == F_STDOUT || type == F_STDERR;
	do {
		size_t n = len > CHUNK ? CHUNK : len;
		if (len > CHUNK && !splits)
			return -1;
		b[0] = MAGIC0;
		b[1] = MAGIC1;
		put_be32(b + 2, s ? s->id : 0);
		b[6] = (uint8_t)type;
		put_be32(b + 7, (uint32_t)n);
		if (n)
			memcpy(b + LINK_HDR, p, n);

		pthread_mutex_lock(&m->write_lock);
		pthread_mutex_lock(&m->lock);
		int dev = m->dev;
		if (s && (s->session != m->session || (s->closed && type != F_CLOSE)))
			dev = -1;
		if (type == F_CLOSE && s)
			s->finished = 1;
		pthread_mutex_unlock(&m->lock);
		int err = dev < 0 || dev_write(dev, b, LINK_HDR + n);
		pthread_mutex_unlock(&m->write_lock);
		if (err)
			return -1;
		p += n;
		len -= n;
	} while (len);
	return 0;
}

int mux_send(struct mux_stream *s, int type, const void *data, size_t len)
{
	return link_send(s->mux, s, type, data, len);
}

void mux_finish(struct mux_stream *s)
{
	link_send(s->mux, s, F_CLOSE, NULL, 0);
}

/* --- the link's thread --- */

struct serve_arg {
	int fd;
	struct mux_stream *s;
};

static void *stream_thread(void *arg)
{
	struct serve_arg a = *(struct serve_arg *)arg;
	free(arg);
	conn_serve(a.fd, a.s);
	return NULL;
}

static void stream_close(struct mux_stream *s)
{
	pthread_mutex_lock(&s->mux->lock);
	s->closed = 1;
	pthread_mutex_unlock(&s->mux->lock);
	shutdown(s->fd, SHUT_RDWR);
	s->qlen = 0;
}

static struct mux_stream *stream_find(struct mux *m, uint32_t id)
{
	struct mux_stream *s;
	pthread_mutex_lock(&m->lock);
	for (s = m->streams; s; s = s->next)
		if (s->id == id && !s->finished && !s->closed && s->session == m->session)
			break;
	pthread_mutex_unlock(&m->lock);
	return s;
}

static struct mux_stream *stream_open(struct mux *m, uint32_t id)
{
	struct mux_stream *s = calloc(1, sizeof(*s));
	struct serve_arg *a = malloc(sizeof(*a));
	int fd[2] = { -1, -1 };
	if (!s || !a || m->count >= MAX_STREAMS || socketpair(AF_UNIX, SOCK_STREAM, 0, fd))
		goto fail;
	set_cloexec(fd[0]);
	set_cloexec(fd[1]);
	set_flag(fd[0], 1);
	*s = (struct mux_stream){ .mux = m, .id = id, .session = m->session, .fd = fd[0] };
	*a = (struct serve_arg){ fd[1], s };
	if (start_thread(NULL, stream_thread, a))
		goto fail;
	s->next = m->streams;
	m->streams = s;
	m->count++;
	return s;
fail:
	if (fd[0] >= 0) {
		close(fd[0]);
		close(fd[1]);
	}
	free(s);
	free(a);
	struct mux_stream tmp = { .mux = m, .id = id, .session = m->session };
	static const char msg[] = "too many streams";
	link_send(m, &tmp, F_ERROR, msg, sizeof(msg) - 1);
	link_send(m, &tmp, F_CLOSE, NULL, 0);
	return NULL;
}

static void stream_flush(struct mux_stream *s)
{
	if (!s->qlen)
		return;
	ssize_t r = write(s->fd, s->q, s->qlen);
	if (r > 0) {
		s->qlen -= (size_t)r;
		memmove(s->q, s->q + r, s->qlen);
	} else if (r < 0 && errno != EAGAIN && errno != EINTR) {
		s->qlen = 0;
	}
	if (!s->qlen) {
		free(s->q);
		s->q = NULL;
	}
}

static void stream_input(struct mux_stream *s, const uint8_t *p, size_t n)
{
	if (!s->qlen) {
		ssize_t r = write(s->fd, p, n);
		if (r < 0 && errno != EAGAIN && errno != EINTR)
			return;
		if (r > 0) {
			p += r;
			n -= (size_t)r;
		}
	}
	if (!n)
		return;
	if (s->qlen + n <= QUEUE_MAX && (s->q || (s->q = malloc(QUEUE_MAX)))) {
		memcpy(s->q + s->qlen, p, n);
		s->qlen += n;
		return;
	}
	static const char msg[] = "too much unacknowledged input";
	link_send(s->mux, s, F_ERROR, msg, sizeof(msg) - 1);
	stream_close(s);
}

/* Nothing more is sent for these streams, not even F_CLOSE, so the host can
 * start over with any ids. */
static void close_all(struct mux *m)
{
	pthread_mutex_lock(&m->lock);
	m->session++;
	pthread_mutex_unlock(&m->lock);
	for (struct mux_stream *s = m->streams; s; s = s->next)
		stream_close(s);
}

struct link_in {
	uint8_t b[64 * 1024];
	size_t pos, end;
	uint32_t left;		/* of the current frame's payload */
	uint32_t id;
	int synced;
};

static int host_frame_ok(const uint8_t *h)
{
	uint32_t len = get_be32(h + 7), id = get_be32(h + 2);
	switch (h[6]) {
	case F_REQUEST: return id && len <= WINDOW;
	case F_STDIN: return id && len <= PAYLOAD_MAX;
	case F_STDIN_CLOSE: case F_CLOSE: return !len;
	case F_RESIZE: case F_SIGNAL: return id && len <= 4096;
	default: return 0;
	}
}

static void link_parse(struct mux *m, struct link_in *in)
{
	while (in->pos < in->end) {
		uint8_t *h = in->b + in->pos;
		size_t have = in->end - in->pos;
		if (in->left) {
			size_t n = have < in->left ? have : in->left;
			struct mux_stream *s = stream_find(m, in->id);
			if (s)
				stream_input(s, h, n);
			in->left -= (uint32_t)n;
			in->pos += n;
			continue;
		}
		int bad = h[0] != MAGIC0 || (have > 1 && h[1] != MAGIC1);
		if (!bad && have < LINK_HDR)
			return;
		if (bad || !host_frame_ok(h)) {
			if (in->synced) {
				static const char msg[] = "lost sync on the link; all streams closed";
				in->synced = 0;
				close_all(m);
				link_send(m, NULL, F_ERROR, msg, sizeof(msg) - 1);
			}
			in->pos++;
			continue;
		}
		in->synced = 1;
		in->pos += LINK_HDR;
		in->id = get_be32(h + 2);
		in->left = get_be32(h + 7);
		struct mux_stream *s = in->id ? stream_find(m, in->id) : NULL;
		if (h[6] == F_CLOSE) {
			if (s) {
				stream_close(s);
			} else if (!in->id) {
				close_all(m);
				link_send(m, NULL, F_CLOSE, NULL, 0);
			}
			continue;
		}
		if (!s && h[6] == F_REQUEST)
			s = stream_open(m, in->id);
		if (s)
			stream_input(s, h + 6, FRAME_HDR);
	}
}

static void reap_streams(struct mux *m, struct pollfd *p)
{
	struct mux_stream **at = &m->streams, *s;
	for (int i = 0; (s = *at); i++) {
		if (p[i].revents & POLLOUT)
			stream_flush(s);
		/* The operation finishes the stream, then closes its socket, which
		 * wakes us; after the flag is set it doesn't touch the stream. */
		pthread_mutex_lock(&m->lock);
		int finished = s->finished;
		pthread_mutex_unlock(&m->lock);
		if (!finished) {
			at = &s->next;
			continue;
		}
		*at = s->next;
		m->count--;
		close(s->fd);
		free(s->q);
		free(s);
	}
}

static int open_device(struct mux *m)
{
	struct stat st;
	if (!strcmp(m->path, "disk") || (!stat(m->path, &st) && S_ISREG(st.st_mode)))
		return line_open(m->path);
	int fd = open(m->path, O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
	struct termios t;
	if (fd < 0)
		return -1;
	if (!tcgetattr(fd, &t)) {
		cfmakeraw(&t);
		t.c_cflag |= CLOCAL | CREAD;
		t.c_cflag &= ~(tcflag_t)(HUPCL | CRTSCTS);
		t.c_iflag &= ~(tcflag_t)(IXON | IXOFF | IXANY);
		t.c_cc[VMIN] = 1;
		t.c_cc[VTIME] = 0;
		cfsetspeed(&t, B115200);
		tcsetattr(fd, TCSAFLUSH, &t);
	}
	return fd;
}

static void serve_link(struct mux *m, struct link_in *in)
{
	struct pollfd p[MAX_STREAMS + 1];
	char hello[512];
	in->pos = in->end = in->left = 0;
	in->synced = 0;
	link_send(m, NULL, F_RESPONSE, hello, (size_t)agent_ready_json(hello, sizeof(hello)));

	for (;;) {
		int n = 0, busy = 0;
		for (struct mux_stream *s = m->streams; s; s = s->next) {
			/* A stream that has been shut is always readable. */
			busy |= s->closed;
			p[n++] = (struct pollfd){ s->closed ? -1 : s->fd, (short)(POLLIN | (s->qlen ? POLLOUT : 0)), 0 };
		}
		p[n] = (struct pollfd){ m->dev, POLLIN, 0 };
		if (poll(p, (nfds_t)n + 1, busy ? 50 : -1) < 0) {
			if (errno != EINTR)
				sleep_ms(10);
			continue;
		}
		int ready = p[n].revents;
		reap_streams(m, p);
		if (!ready)
			continue;
		if (in->pos == in->end)
			in->pos = in->end = 0;
		if (sizeof(in->b) - in->end < 4096) {
			memmove(in->b, in->b + in->pos, in->end - in->pos);
			in->end -= in->pos;
			in->pos = 0;
		}
		ssize_t r = read(m->dev, in->b + in->end, sizeof(in->b) - in->end);
		if (r > 0) {
			in->end += (size_t)r;
			link_parse(m, in);
		} else if (r == 0 || (errno != EAGAIN && errno != EINTR)) {
			return;
		}
	}
}

static void *mux_thread(void *arg)
{
	struct mux *m = arg;
	struct link_in *in = malloc(sizeof(*in));
	int wait = 1, said = 0;
	while (in) {
		int fd = open_device(m);
		if (fd < 0) {
			if (!said && errno != ENOENT && errno != ENXIO) {
				agent_log("mux: %s: %s", m->path, strerror(errno));
				said = 1;
			}
			sleep_ms(wait);
			wait = wait < 50 ? wait * 2 : 100;
			continue;
		}
		said = 0;
		uint64_t opened = now_ns();
		pthread_mutex_lock(&m->lock);
		m->dev = fd;
		m->session++;
		pthread_mutex_unlock(&m->lock);
		serve_link(m, in);
		pthread_mutex_lock(&m->write_lock);
		pthread_mutex_lock(&m->lock);
		m->dev = -1;
		pthread_mutex_unlock(&m->lock);
		pthread_mutex_unlock(&m->write_lock);
		close(fd);
		close_all(m);
		wait = now_ns() - opened > 1000000000 ? 1 : wait < 50 ? wait * 2 : 100;
		sleep_ms(wait);
	}
	return NULL;
}

int mux_start(const char *device)
{
	struct mux *m = calloc(1, sizeof(*m));
	if (!m)
		return -1;
	m->path = device;
	m->dev = -1;
	pthread_mutex_init(&m->lock, NULL);
	pthread_mutex_init(&m->write_lock, NULL);
	return start_thread(NULL, mux_thread, m);
}
