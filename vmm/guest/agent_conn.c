#include "agent_int.h"

#include <errno.h>
#include <poll.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/uio.h>
#include <unistd.h>

#define POOL 16
#define ACK_EVERY 32768

static pthread_mutex_t pool_lock = PTHREAD_MUTEX_INITIALIZER;
static uint8_t *pool[POOL];
static int pooled;

uint8_t *buf_get(void)
{
	uint8_t *b = NULL;
	pthread_mutex_lock(&pool_lock);
	if (pooled)
		b = pool[--pooled];
	pthread_mutex_unlock(&pool_lock);
	return b ? b : malloc(IO_BUF);
}

void buf_put(uint8_t *b)
{
	pthread_mutex_lock(&pool_lock);
	if (b && pooled < POOL) {
		pool[pooled++] = b;
		b = NULL;
	}
	pthread_mutex_unlock(&pool_lock);
	free(b);
}

static uint32_t frame_limit(int type)
{
	switch (type) {
	case F_REQUEST: return MAX_REQUEST;
	case F_STDIN: return MAX_STDIN;
	case F_STDIN_CLOSE: case F_STDOUT: case F_STDERR: case F_EXIT: case F_RESIZE:
	case F_ERROR: case F_SIGNAL: case F_RESPONSE: return MAX_CONTROL;
	default: return 0;
	}
}

int frame_next(struct frame_parser *fp, uint8_t **p, size_t *n, struct parser_ev *ev)
{
	while (fp->hlen < FRAME_HDR) {
		if (!*n)
			return 0;
		fp->hdr[fp->hlen++] = *(*p)++;
		(*n)--;
		if (fp->hlen < FRAME_HDR)
			continue;
		uint32_t limit = frame_limit(fp->hdr[0]);
		fp->left = get_be32(fp->hdr + 1);
		fp->acclen = 0;
		if (!limit || fp->left > limit)
			return -1;
	}
	ev->type = fp->hdr[0];
	size_t take = *n < fp->left ? *n : fp->left;

	if (ev->type == F_STDIN) {
		if (!take && fp->left)
			return 0;
		ev->data = *p;
		ev->len = take;
		*p += take;
		*n -= take;
		fp->left -= (uint32_t)take;
		if (!fp->left)
			fp->hlen = 0;
		return 1;
	}

	if (fp->acclen + take + 1 > fp->acccap) {
		size_t cap = fp->acccap ? fp->acccap : 1024;
		while (cap < fp->acclen + take + 1)
			cap *= 2;
		uint8_t *a = realloc(fp->acc, cap);
		if (!a)
			return -1;
		fp->acc = a;
		fp->acccap = cap;
	}
	if (take)
		memcpy(fp->acc + fp->acclen, *p, take);
	fp->acclen += take;
	*p += take;
	*n -= take;
	fp->left -= (uint32_t)take;
	if (fp->left)
		return 0;
	fp->hlen = 0;
	fp->acc[fp->acclen] = 0;
	ev->data = fp->acc;
	ev->len = fp->acclen;
	return 1;
}

void frame_free(struct frame_parser *fp)
{
	free(fp->acc);
	memset(fp, 0, sizeof(*fp));
}

int conn_fill(struct conn *c)
{
	if (c->pos == c->end)
		c->pos = c->end = 0;
	if (c->end == IO_BUF)
		return 1;
	ssize_t r = recv(c->fd, c->in + c->end, IO_BUF - c->end, MSG_DONTWAIT);
	if (r > 0)
		c->end += (size_t)r;
	else if (r == 0) {
		errno = 0;
		return 0;
	} else if (errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR)
		return 0;
	return 1;
}

int conn_next(struct conn *c, struct parser_ev *ev)
{
	for (;;) {
		uint8_t *p = c->in + c->pos;
		size_t n = c->end - c->pos;
		int r = frame_next(&c->fp, &p, &n, ev);
		c->pos = c->end - n;
		if (r)
			return r > 0;
		struct pollfd pfd = { c->fd, POLLIN, 0 };
		if (poll(&pfd, 1, -1) < 0 && errno != EINTR)
			return 0;
		if (!conn_fill(c))
			return 0;
	}
}

/* The socket is left blocking and signals blocked, because XNU's vsock loses
 * data otherwise: when the peer's credit runs out, a non-blocking or an
 * interrupted write reports bytes as written that it has dropped (vsock_send
 * frees them, and write() sees EWOULDBLOCK or EINTR after progress). Nor does
 * poll's POLLOUT take the credit into account.
 *
 * No write is longer than 64 KB either: sosend() makes a packet of each 64 KB,
 * and in macOS 11 only a write's first packet has its length filled in; the
 * others go out empty, and the write still reports all bytes as written. */
#define VSOCK_WRITE 65536

static int write_all(int fd, struct iovec *iov, int cnt)
{
	while (cnt) {
		size_t whole = iov->iov_len, len = whole < VSOCK_WRITE ? whole : VSOCK_WRITE;
		int n = cnt > 1 && whole + iov[1].iov_len <= VSOCK_WRITE ? 2 : 1;
		iov->iov_len = len;
		ssize_t r = writev(fd, iov, n);
		iov->iov_len = whole;
		if (r < 0) {
			if (errno == EINTR)
				continue;
			return -1;
		}
		while (cnt && (size_t)r >= iov->iov_len) {
			r -= (ssize_t)iov->iov_len;
			iov++;
			cnt--;
		}
		if (cnt) {
			iov->iov_base = (char *)iov->iov_base + r;
			iov->iov_len -= (size_t)r;
		}
	}
	return 0;
}

int conn_write(struct conn *c, uint8_t *frames, size_t len)
{
	if (c->dead)
		return -1;
	if (!c->mux) {
		struct iovec v = { frames, len };
		if (write_all(c->fd, &v, 1))
			c->dead = 1;
	} else {
		while (len && !c->dead) {
			size_t n = get_be32(frames + 1);
			if (mux_send(c->mux, frames[0], frames + FRAME_HDR, n))
				c->dead = 1;
			frames += FRAME_HDR + n;
			len -= FRAME_HDR + n;
		}
	}
	return c->dead ? -1 : 0;
}

int conn_send(struct conn *c, int type, const void *data, size_t len)
{
	if (c->dead)
		return -1;
	if (c->mux) {
		if (mux_send(c->mux, type, data, len))
			c->dead = 1;
	} else {
		uint8_t hdr[FRAME_HDR];
		struct iovec v[2] = { { hdr, FRAME_HDR }, { (void *)(uintptr_t)data, len } };
		hdr[0] = (uint8_t)type;
		put_be32(hdr + 1, (uint32_t)len);
		if (write_all(c->fd, v, len ? 2 : 1))
			c->dead = 1;
	}
	return c->dead ? -1 : 0;
}

int conn_sendf(struct conn *c, int type, const char *fmt, ...)
{
	char b[2048];
	va_list ap;
	va_start(ap, fmt);
	int n = vsnprintf(b, sizeof(b), fmt, ap);
	va_end(ap);
	if (n < 0)
		return -1;
	return conn_send(c, type, b, (size_t)n < sizeof(b) ? (size_t)n : sizeof(b) - 1);
}

void conn_consumed(struct conn *c, size_t n)
{
	if (!c->mux)
		return;
	c->unacked += (uint32_t)n;
	if (c->unacked >= ACK_EVERY) {
		uint8_t b[4];
		put_be32(b, c->unacked);
		c->unacked = 0;
		mux_send(c->mux, F_ACK, b, 4);
	}
}

static void ping_serve(struct conn *c)
{
	char b[2048];
	int n = agent_info_json(b, sizeof(b));
	conn_send(c, F_RESPONSE, b, (size_t)n);
}

/* Closing a vsock socket sends a reset at once, and the host may throw away
 * what it hasn't passed on yet; so the host closes first. */
void conn_linger(struct conn *c, int ms)
{
	uint64_t end = now_ns() + (uint64_t)ms * 1000000;
	if (c->mux || c->dead)
		return;
	shutdown(c->fd, SHUT_WR);
	for (;;) {
		uint64_t now = now_ns();
		struct pollfd p = { c->fd, POLLIN, 0 };
		if (now >= end || poll(&p, 1, (int)((end - now) / 1000000) + 1) < 0)
			return;
		c->pos = c->end = 0;
		if (p.revents && !conn_fill(c))
			return;
	}
}

void conn_serve(int fd, struct mux_stream *mux)
{
	struct conn c = { .fd = fd, .mux = mux, .in = buf_get() };
	struct parser_ev ev;
	struct json_doc doc = { 0 };

	if (!c.in || !conn_next(&c, &ev)) {
		if (c.in && c.fp.hlen == FRAME_HDR)
			conn_sendf(&c, F_ERROR, "expected a request frame");
	} else if (ev.type != F_REQUEST || json_parse(&doc, (char *)ev.data, ev.len) ||
		   doc.root->type != JSON_OBJECT) {
		conn_sendf(&c, F_ERROR, "expected a request frame");
	} else {
		/* The document's strings live in the parser's buffer. */
		uint8_t *owned = c.fp.acc;
		c.fp.acc = NULL;
		c.fp.acccap = 0;
		const char *op = json_string(json_get(doc.root, "op"));
		if (!op)
			conn_sendf(&c, F_ERROR, "the request has no op");
		else if (!strcmp(op, "ping"))
			ping_serve(&c);
		else if (!strcmp(op, "exec"))
			exec_serve(&c, doc.root);
		else if (!strcmp(op, "put"))
			put_serve(&c, doc.root);
		else if (!strcmp(op, "get"))
			get_serve(&c, doc.root);
		else if (!strcmp(op, "connect"))
			connect_serve(&c, doc.root);
		else if (!strcmp(op, "refresh"))
			refresh_serve(&c, doc.root);
		else if (!strcmp(op, "shutdown"))
			shutdown_serve(&c);
		else
			conn_sendf(&c, F_ERROR, "unknown op %.64s", op);
		json_free(&doc);
		free(owned);
	}
	json_free(&doc);
	if (c.in)
		conn_linger(&c, LINGER_MS);
	buf_put(c.in);
	frame_free(&c.fp);
	if (mux)
		mux_finish(mux);
	close(fd);
}
