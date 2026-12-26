#include "agent_int.h"

#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#define CONNECT_MS 10000
#define CHECK_MS 1000		/* how often a stuck pipe looks whether the host is still there */
#define TAKE_MS 500
#define TAKE_AT_ONCE 64
#define DISCARD_MS 1000

/* Each direction has a thread, because writing to a vsock has to block (see
 * write_all() in agent_conn.c). The connection's own one takes the host's data. */
struct pipe {
	struct conn *c;
	int tcp;
	uint8_t *buf;
	pthread_mutex_t lock;
	pthread_cond_t cond;
	int done;		/* the server has ended its side */
	int broken;		/* not in an orderly way, or the host doesn't take its data */
};

static int dial(const char *host, int port)
{
	struct sockaddr_in a = { .sin_family = AF_INET, .sin_port = htons((uint16_t)port) };
	struct sockaddr_in6 a6 = { .sin6_family = AF_INET6, .sin6_port = htons((uint16_t)port) };
	int six = inet_pton(AF_INET, host, &a.sin_addr) != 1, err = 0, on = 1;

	if (six && inet_pton(AF_INET6, host, &a6.sin6_addr) != 1) {
		errno = EINVAL;
		return -1;
	}
	int fd = socket(six ? AF_INET6 : AF_INET, SOCK_STREAM, 0);
	if (fd < 0)
		return -1;
	set_cloexec(fd);
	set_flag(fd, 1);
	if (connect(fd, six ? (struct sockaddr *)&a6 : (struct sockaddr *)&a, six ? sizeof(a6) : sizeof(a))) {
		struct pollfd p = { fd, POLLOUT, 0 };
		socklen_t n = sizeof(err);
		err = errno == EINPROGRESS ? 0 : errno;
		if (!err && (poll(&p, 1, CONNECT_MS) != 1 || getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &n)))
			err = ETIMEDOUT;
	}
	if (err) {
		close(fd);
		errno = err;
		return -1;
	}
	setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &on, sizeof(on));
	return fd;
}

/* The host has closed the connection, not just its sending side. macOS says so of a socket whose sending side is shut
 * here, too. */
static int host_gone(struct pipe *p)
{
	struct pollfd f = { p->c->fd, POLLOUT, 0 };
	int gone;

	pthread_mutex_lock(&p->lock);
	gone = p->broken || (!p->done && poll(&f, 1, 0) == 1 && (f.revents & (POLLHUP | POLLERR | POLLNVAL)));
#ifdef __linux__
	/* Its poll() doesn't tell for a vsock. */
	gone |= !p->done && send(p->c->fd, "", 0, MSG_DONTWAIT) < 0 && errno == EPIPE;
#endif
	pthread_mutex_unlock(&p->lock);
	return gone;
}

static void *from_server(void *arg)
{
	struct pipe *p = arg;
	struct pollfd f = { p->tcp, POLLIN, 0 };
	int broken = 0;

	for (;;) {
		poll(&f, 1, -1);
		ssize_t n = recv(p->tcp, p->buf, IO_BUF, 0);
		if (n < 0 && (errno == EINTR || errno == EAGAIN))
			continue;
		if (n < 0 || (n > 0 && conn_write(p->c, p->buf, (size_t)n)))
			broken = 1;
		if (n <= 0 || broken)
			break;
	}
	pthread_mutex_lock(&p->lock);
	p->done = 1;
	p->broken |= broken;
	pthread_cond_signal(&p->cond);
	pthread_mutex_unlock(&p->lock);
	shutdown(p->c->fd, broken ? SHUT_RDWR : SHUT_WR);
	return NULL;
}

enum end { ENDED, REFUSED, GONE };

static enum end to_server(struct pipe *p)
{
	struct conn *c = p->c;

	for (;;) {
		while (c->pos < c->end) {
			struct pollfd f = { p->tcp, POLLOUT, 0 };
			ssize_t n = write(p->tcp, c->in + c->pos, c->end - c->pos);
			if (n >= 0)
				c->pos += (size_t)n;
			else if (errno != EAGAIN && errno != EINTR)
				return REFUSED;
			else if (poll(&f, 1, CHECK_MS) == 0 && host_gone(p))
				return GONE;
		}
		struct pollfd f = { c->fd, POLLIN, 0 };
		poll(&f, 1, -1);
		if (!conn_fill(c))
			return errno || host_gone(p) ? GONE : ENDED;
	}
}

static enum end wait_for_server(struct pipe *p)
{
	int done = 0;

	while (!done) {
		struct timeval now;
		gettimeofday(&now, NULL);
		struct timespec ts = { now.tv_sec + CHECK_MS / 1000, now.tv_usec * 1000 };
		pthread_mutex_lock(&p->lock);
		if (!p->done)
			pthread_cond_timedwait(&p->cond, &p->lock, &ts);
		done = p->done;
		pthread_mutex_unlock(&p->lock);
		if (!done && host_gone(p))
			return GONE;
	}
	return ENDED;
}

/* Both sides have ended, so nothing will tell when the host has taken the rest, and closing may cost it that (see
 * conn_linger()). */
static void let_host_take(void)
{
	static int waiting;

	if (__atomic_add_fetch(&waiting, 1, __ATOMIC_RELAXED) <= TAKE_AT_ONCE)
		sleep_ms(TAKE_MS);
	__atomic_sub_fetch(&waiting, 1, __ATOMIC_RELAXED);
}

static void pipe_serve(struct conn *c, int tcp)
{
	struct pipe p = { .c = c, .tcp = tcp, .buf = buf_get(), .lock = PTHREAD_MUTEX_INITIALIZER, .cond = PTHREAD_COND_INITIALIZER };
	struct linger reset = { 1, 0 };
	enum end end = GONE;
	pthread_t back;
	int started = p.buf && !start_thread(&back, from_server, &p);

	if (started && (end = to_server(&p)) == ENDED) {
		shutdown(tcp, SHUT_WR);
		end = wait_for_server(&p);
	}
	if (end == GONE) {
		setsockopt(tcp, SOL_SOCKET, SO_LINGER, &reset, sizeof(reset));
		shutdown(c->fd, SHUT_RDWR);
		/* Only wakes the thread: ending the other side would look like an orderly end to the server. */
		shutdown(tcp, SHUT_RD);
	}
	if (started)
		pthread_join(back, NULL);
	close(tcp);
	buf_put(p.buf);
	if (end == REFUSED && !p.broken)
		conn_linger(c, DISCARD_MS);
	else if (end == ENDED && !p.broken)
		let_host_take();
	c->dead = 1;
}

void connect_serve(struct conn *c, struct json *req)
{
	const struct json *jhost = json_get(req, "host");
	const char *host = json_string(jhost);
	int port = (int)json_int(json_get(req, "port"), 1, 65535, 0), fd;

	if (c->mux) {
		conn_sendf(c, F_ERROR, "connect works over vsock only");
		return;
	}
	if (!port || (!host && jhost && jhost->type != JSON_NULL)) {
		conn_sendf(c, F_ERROR, "connect needs a port from 1 to 65535, and a host only as a numeric address");
		return;
	}
	fd = dial(host ? host : "127.0.0.1", port);
	if (fd < 0 && !host && errno == ECONNREFUSED && (fd = dial("::1", port)) < 0)
		errno = ECONNREFUSED;
	if (fd < 0) {
		int e = errno;
		if (e == ECONNREFUSED)
			conn_sendf(c, F_ERROR, "refused: nothing listens on port %d%s%.64s", port, host ? " of " : "", host ? host : "");
		else
			conn_sendf(c, F_ERROR, "failed: %.64s port %d: %s", host ? host : "127.0.0.1", port, strerror(e));
		return;
	}
	if (conn_sendf(c, F_RESPONSE, "{\"connected\":true}")) {
		close(fd);
		return;
	}
	pipe_serve(c, fd);
}
