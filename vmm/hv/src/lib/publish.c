/*
 * -p [IP:]HOSTPORT:GUESTPORT publishes a TCP port of the guest without a network card. This listens on the host and has the
 * agent in the guest connect to the port there: the operation "connect" of docs/spec/agent-protocol.md, over the socket
 * that the virtio-sock device offers to any program. One thread serves all connections.
 *
 * As with docker, a client's connection is accepted at once and reset if nothing listens in the guest. While the guest
 * still starts, the clients wait and one of them tries for all until the agent answers.
 *
 * What one side doesn't take yet is kept, at most BLOCK bytes in each direction, and until it is gone nothing more is
 * read from the other side.
 */

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/queue.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>
#include <xhyve/publish.h>

#define AGENT_PORT 7070
#define FRAME_REQUEST 1
#define FRAME_ERROR 8
#define FRAME_RESPONSE 10
#define FRAME_HEADER 5

#define MOST_PORTS 256
/* Leaves room among the virtio-sock device's 1024 connections for commands. */
#define MOST_LINKS 800
/* The agent's queue for new connections holds 128. */
#define MOST_CALLS 64
#define WANT_FILES 4096
#define BLOCK (256 * 1024)

/* All in milliseconds. */
#ifndef BOOT_WAIT
#define BOOT_WAIT 120000	/* for the agent's first answer ever */
#define ANSWER_WAIT 15000	/* for any later one */
#endif
#define RETRY_FIRST 5
#define RETRY_MOST 100
#define RETRY_FOR 1000		/* once the agent has answered before */
#define ACCEPT_PAUSE 100	/* after an error such as too many open files */
#define CHECK_EVERY 1000	/* for a side that left while nothing is read from it */
#define DISCARD_FOR 1000

struct port {
	struct sockaddr_storage addr;
	socklen_t addr_len;
	uint16_t guest;
	int fd;
	bool complained;
};

/* One direction of a connection */
struct way {
	uint8_t *rest;
	size_t at, len;
	bool ended;		/* nothing more to read */
	bool shut;		/* and the other side knows */
};

struct link {
	TAILQ_ENTRY(link) next;
	enum { WAITING, CALLING, OPEN, DISCARDING } state;
	struct port *port;
	int client, guest;
	int client_slot, guest_slot;	/* in the poll set, or -1 */
	int64_t called, retry_at, deadline, check_at;
	bool sent;		/* some of the client's data went to the guest */
	bool gone;		/* the guest's end takes nothing more */
	struct way in, out;	/* to the guest, from the guest */
	uint8_t answer[FRAME_HEADER + 512];
	size_t answer_len;
};

static struct port ports[MOST_PORTS];
static int nports;

static struct sockaddr_un device;
static uint32_t cid;

/* The thread's */
static TAILQ_HEAD(, link) links = TAILQ_HEAD_INITIALIZER(links);
static int nlinks, npending;	/* pending: not OPEN yet */
static bool answered, probing;
static int retry_delay = RETRY_FIRST;
static int64_t now, accept_after, probe_at;
static uint8_t block[BLOCK];

/* --- options --- */

static bool
number(const char *s, size_t len, long least, uint16_t *out)
{
	long n = 0;

	if (len == 0 || len > 5)
		return (false);
	for (; len > 0; s++, len--) {
		if (*s < '0' || *s > '9')
			return (false);
		n = n * 10 + (*s - '0');
	}
	*out = (uint16_t)n;
	return (n >= least && n <= 65535);
}

const char *
publish_add(const char *spec)
{
	struct port *p = &ports[nports];
	struct sockaddr_in *v4 = (struct sockaddr_in *)&p->addr;
	struct sockaddr_in6 *v6 = (struct sockaddr_in6 *)&p->addr;
	size_t len = strcspn(spec, "/");
	const char *protocol = spec + len, *guest, *host;
	char text[128], ip[INET6_ADDRSTRLEN + 2] = "127.0.0.1";
	uint16_t host_port;

	if (*protocol != '\0' && strcmp(protocol, "/tcp") != 0)
		return (strcmp(protocol, "/udp") == 0 ? "UDP ports can't be published, only TCP" : "the protocol can only be tcp");
	if (nports == MOST_PORTS)
		return ("too many ports");
	if (len >= sizeof(text))
		return ("too long");
	memcpy(text, spec, len);
	text[len] = '\0';
	if ((guest = strrchr(text, ':')) == NULL)
		return ("expected [IP:]HOSTPORT:GUESTPORT");
	text[guest++ - text] = '\0';
	if ((host = strrchr(text, ':')) != NULL) {
		size_t n = (size_t)(host++ - text);
		bool six = n > 2 && text[0] == '[' && text[n - 1] == ']';

		if (n - (six ? 2 : 0) >= sizeof(ip))
			return ("the address isn't an IP address");
		snprintf(ip, sizeof(ip), "%.*s", (int)(n - (six ? 2 : 0)), text + (six ? 1 : 0));
		if (!six && strchr(ip, ':') != NULL && number(host, strlen(host), 0, &host_port))
			return ("an IPv6 address needs brackets, as in [::1]:8080:80");
	} else
		host = text;
	if (!number(host, strlen(host), 0, &host_port))
		return ("the host's port isn't a number from 0 to 65535");
	if (!number(guest, strlen(guest), 1, &p->guest))
		return ("the guest's port isn't a number from 1 to 65535");

	memset(&p->addr, 0, sizeof(p->addr));
	if (inet_pton(AF_INET, ip, &v4->sin_addr) == 1) {
		v4->sin_family = AF_INET;
		v4->sin_port = htons(host_port);
		p->addr_len = sizeof(*v4);
	} else if (inet_pton(AF_INET6, ip, &v6->sin6_addr) == 1) {
		v6->sin6_family = AF_INET6;
		v6->sin6_port = htons(host_port);
		p->addr_len = sizeof(*v6);
	} else
		return ("the address isn't an IP address");
	p->fd = -1;
	nports++;
	return (NULL);
}

int
publish_count(void)
{
	return (nports);
}

/* --- listening --- */

static void
port_name(const struct port *p, char *out, size_t size)
{
	const struct sockaddr_in *v4 = (const struct sockaddr_in *)&p->addr;
	const struct sockaddr_in6 *v6 = (const struct sockaddr_in6 *)&p->addr;
	char ip[INET6_ADDRSTRLEN];

	if (p->addr.ss_family == AF_INET)
		snprintf(out, size, "%s:%u", inet_ntop(AF_INET, &v4->sin_addr, ip, sizeof(ip)), ntohs(v4->sin_port));
	else
		snprintf(out, size, "[%s]:%u", inet_ntop(AF_INET6, &v6->sin6_addr, ip, sizeof(ip)), ntohs(v6->sin6_port));
}

static int
set_up(int fd)
{
	int flags = fcntl(fd, F_GETFL);

	return (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0 || fcntl(fd, F_SETFD, FD_CLOEXEC) < 0 ? -1 : 0);
}

/* Does a program answer at the address? */
static bool
in_use(const struct port *p)
{
	struct sockaddr_storage addr = p->addr;
	struct sockaddr_in *v4 = (struct sockaddr_in *)&addr;
	struct sockaddr_in6 *v6 = (struct sockaddr_in6 *)&addr;
	struct pollfd f = { .events = POLLOUT };
	int error = -1;
	socklen_t len = sizeof(error);

	if (addr.ss_family == AF_INET && v4->sin_addr.s_addr == htonl(INADDR_ANY))
		v4->sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	if (addr.ss_family == AF_INET6 && IN6_IS_ADDR_UNSPECIFIED(&v6->sin6_addr))
		v6->sin6_addr = in6addr_loopback;
	if ((f.fd = socket(addr.ss_family, SOCK_STREAM, 0)) < 0)
		return (true);
	if (set_up(f.fd) < 0)
		error = errno;
	else if (connect(f.fd, (struct sockaddr *)&addr, p->addr_len) == 0)
		error = 0;
	else if (errno != EINPROGRESS)
		error = errno;
	else if (poll(&f, 1, 1000) == 1)
		getsockopt(f.fd, SOL_SOCKET, SO_ERROR, &error, &len);
	close(f.fd);
	return (error != ECONNREFUSED);
}

/*
 * Without SO_REUSEADDR old connections of an earlier run hold the port.  With it, macOS also gives it away a second time
 * if the other program listens on all addresses and this asks for one, or the other way round.  So it is used only where
 * nobody answers.
 */
static int
take_port(struct port *p)
{
	int fd, error, on = 1;

	for (int reuse = 0;; reuse = 1) {
		if ((fd = socket(p->addr.ss_family, SOCK_STREAM, 0)) < 0)
			return (-1);
		if (reuse)
			setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, sizeof(on));
		if (p->addr.ss_family == AF_INET6)
			setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &on, sizeof(on));
		if (set_up(fd) == 0 && bind(fd, (struct sockaddr *)&p->addr, p->addr_len) == 0 && listen(fd, SOMAXCONN) == 0)
			break;
		error = errno;
		close(fd);
		if (error != EADDRINUSE || reuse || in_use(p)) {
			errno = error;
			return (-1);
		}
	}
	/* Linux wants it on the old connections, too, which get it from here. */
	setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, sizeof(on));
	p->fd = fd;
	/* The system chose the port if it was 0. */
	return (getsockname(fd, (struct sockaddr *)&p->addr, &p->addr_len));
}

int
publish_listen(void)
{
	char name[INET6_ADDRSTRLEN + 16];

	for (int i = 0; i < nports; i++)
		if (take_port(&ports[i]) < 0) {
			int error = errno;

			port_name(&ports[i], name, sizeof(name));
			fprintf(stderr, "uvm-vmm: cannot publish port %s: %s\n", name,
				error == EADDRINUSE ? "it is taken" : strerror(error));
			return (-1);
		}
	for (int i = 0; i < nports; i++) {
		port_name(&ports[i], name, sizeof(name));
		fprintf(stderr, "uvm-vmm: port %s -> %u\n", name, ports[i].guest);
	}
	return (0);
}

/* --- connections --- */

static int64_t
now_ms(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ((int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000);
}

static bool
try_later(void)
{
	return (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR);
}

static void
hang_up(struct link *l)
{
	if (l->state == CALLING && !answered)
		probing = false;
	if (l->guest >= 0)
		close(l->guest);
	l->guest = l->guest_slot = -1;
}

static void
link_free(struct link *l, bool reset)
{
	struct linger now_or_never = { .l_onoff = 1, .l_linger = 0 };

	hang_up(l);
	if (l->state == WAITING || l->state == CALLING)
		npending--;
	if (reset)
		setsockopt(l->client, SOL_SOCKET, SO_LINGER, &now_or_never, sizeof(now_or_never));
	close(l->client);
	free(l->in.rest);
	free(l->out.rest);
	TAILQ_REMOVE(&links, l, next);
	nlinks--;
	free(l);
}

static void
call_later(struct link *l)
{
	hang_up(l);
	l->state = WAITING;
	l->answer_len = 0;
	l->retry_at = now + RETRY_FIRST;
	if (!answered) {
		probe_at = now + retry_delay;
		if (retry_delay < RETRY_MOST)
			retry_delay *= 2;
	}
}

static void
call(struct link *l)
{
	char hello[128];
	int n, room = BLOCK;

	if ((l->guest = socket(AF_UNIX, SOCK_STREAM, 0)) < 0) {
		call_later(l);
		return;
	}
	setsockopt(l->guest, SOL_SOCKET, SO_SNDBUF, &room, sizeof(room));
	setsockopt(l->guest, SOL_SOCKET, SO_RCVBUF, &room, sizeof(room));
	n = snprintf(hello, sizeof(hello), "%08x.%08x\n", cid, AGENT_PORT);
	int text = snprintf(hello + n + FRAME_HEADER, sizeof(hello) - (size_t)n - FRAME_HEADER,
			    "{\"op\":\"connect\",\"port\":%u}", l->port->guest);
	hello[n] = FRAME_REQUEST;
	hello[n + 1] = hello[n + 2] = hello[n + 3] = 0;
	hello[n + 4] = (char)text;
	n += FRAME_HEADER + text;
	if (set_up(l->guest) < 0 || connect(l->guest, (struct sockaddr *)&device, sizeof(device)) < 0 ||
	    write(l->guest, hello, (size_t)n) != n) {
		call_later(l);
		return;
	}
	l->state = CALLING;
	if (!answered)
		probing = true;
	else if (l->called == 0) {
		l->called = now;
		l->deadline = now + ANSWER_WAIT;
	}
}

static void
guest_gone(struct link *l)
{
	l->gone = l->in.ended = l->in.shut = true;
	l->in.len = 0;
}

/* Once both directions have ended. A client that hasn't ended its own gets a reset only after a while, because that may
 * cost it what it hasn't read yet. */
static void
settle(struct link *l)
{
	if (l->state != OPEN || !l->in.shut || !l->out.shut)
		return;
	if (!l->gone) {
		link_free(l, false);
		return;
	}
	hang_up(l);
	l->state = DISCARDING;
	l->deadline = now + DISCARD_FOR;
}

enum moved { MOVED, FROM_FAILED, TO_FAILED };

static enum moved
move(struct way *w, int from, int to)
{
	const uint8_t *data = w->rest + w->at;
	ssize_t n;

	if (w->len == 0 && !w->ended) {
		n = recv(from, block, BLOCK, 0);
		if (n < 0)
			return (try_later() ? MOVED : FROM_FAILED);
		w->ended = n == 0;
		w->len = (size_t)n;
		w->at = 0;
		data = block;
	}
	while (w->len > 0) {
		n = send(to, data, w->len, 0);
		if (n < 0 && errno == EINTR)
			continue;
		if (n < 0 && !try_later())
			return (TO_FAILED);
		if (n < 0)
			break;
		data += n;
		w->at += (size_t)n;
		w->len -= (size_t)n;
	}
	if (w->len == 0) {
		free(w->rest);
		w->rest = NULL;
		w->at = 0;
		if (w->ended && !w->shut) {
			shutdown(to, SHUT_WR);
			w->shut = true;
		}
	} else if (w->rest == NULL) {
		if ((w->rest = malloc(w->len)) == NULL)
			return (TO_FAILED);
		memcpy(w->rest, data, w->len);
		w->at = 0;
	}
	return (MOVED);
}

/* Whether the other end was closed, not only its sending side; not to be asked once the sending side is shut here. */
static bool
closed(int fd)
{
	struct pollfd f = { .fd = fd, .events = POLLOUT };

	return (poll(&f, 1, 0) == 1 && (f.revents & (POLLHUP | POLLERR | POLLNVAL)) != 0);
}

/* The agent's answer is read to its last byte and no further. False when the link is gone. */
static bool
read_answer(struct link *l)
{
	size_t want = FRAME_HEADER;
	ssize_t n;

	for (;;) {
		if (l->answer_len >= FRAME_HEADER) {
			const uint8_t *a = l->answer;
			uint32_t size = (uint32_t)a[1] << 24 | (uint32_t)a[2] << 16 | (uint32_t)a[3] << 8 | a[4];

			if (size > sizeof(l->answer) - FRAME_HEADER)
				size = sizeof(l->answer) - FRAME_HEADER;
			want = FRAME_HEADER + size;
			if (l->answer_len == want)
				break;
		}
		n = recv(l->guest, l->answer + l->answer_len, want - l->answer_len, 0);
		if (n < 0 && try_later())
			return (true);
		if (n <= 0) {
			/* Nobody listens for the agent's port yet, or its queue is full. */
			if (!l->sent && (!answered || now < l->called + RETRY_FOR))
				call_later(l);
			else {
				link_free(l, true);
				return (false);
			}
			return (true);
		}
		l->answer_len += (size_t)n;
	}
	if (!answered) {
		answered = true;
		probing = false;
	}
	if (l->answer[0] != FRAME_RESPONSE) {
		const char *text = (const char *)l->answer + FRAME_HEADER;
		int len = (int)(want - FRAME_HEADER);

		if (!l->port->complained && (len < 8 || memcmp(text, "refused:", 8) != 0)) {
			l->port->complained = true;
			fprintf(stderr, "uvm-vmm: published port %u: the agent in the guest says: %.*s\r\n", l->port->guest, len, text);
		}
		link_free(l, true);
		return (false);
	}
	l->state = OPEN;
	npending--;
	return (true);
}

static void
serve(struct link *l, short client, short guest)
{
	const short in = POLLIN | POLLHUP | POLLERR | POLLNVAL, out = POLLOUT | POLLHUP | POLLERR | POLLNVAL;
	enum moved m;

	if (l->state == DISCARDING) {
		ssize_t n = recv(l->client, block, BLOCK, 0);

		if (n == 0 || (n < 0 && !try_later()))
			link_free(l, false);
		return;
	}
	if (l->in.len > 0 ? guest & out : client & in) {
		m = move(&l->in, l->client, l->guest);
		l->sent = true;
		if (m == FROM_FAILED) {
			link_free(l, true);
			return;
		}
		if (m == TO_FAILED)
			guest_gone(l);
	}
	if (l->state == CALLING) {
		if ((guest & in) && !read_answer(l))
			return;
	} else if (l->state == OPEN && (l->out.len > 0 ? client & out : guest & in)) {
		m = move(&l->out, l->guest, l->client);
		if (m == TO_FAILED) {
			link_free(l, true);
			return;
		}
		if (m == FROM_FAILED) {
			l->out.ended = l->out.shut = true;
			shutdown(l->client, SHUT_WR);
			guest_gone(l);
		} else if (l->out.shut && !l->in.shut && closed(l->guest))
			guest_gone(l);
	}
	settle(l);
}

/* macOS takes a client from the queue and drops it when there is no file left for it; Linux leaves it there. */
static int
accept_client(int listener)
{
	int spare = dup(listener);

	if (spare < 0)
		return (-1);
	close(spare);
	return (accept(listener, NULL, NULL));
}

static void
accept_clients(struct port *p)
{
	struct link *l;
	int fd, on = 1;

	while (nlinks < MOST_LINKS && npending < MOST_CALLS) {
		if ((fd = accept_client(p->fd)) < 0) {
			if (!try_later() && errno != ECONNABORTED)
				accept_after = now + ACCEPT_PAUSE;
			return;
		}
		if (set_up(fd) < 0 || (l = calloc(1, sizeof(*l))) == NULL) {
			close(fd);
			accept_after = now + ACCEPT_PAUSE;
			return;
		}
		setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &on, sizeof(on));
		setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, &on, sizeof(on));
		l->port = p;
		l->client = fd;
		l->guest = l->client_slot = l->guest_slot = -1;
		l->deadline = now + BOOT_WAIT;
		TAILQ_INSERT_TAIL(&links, l, next);
		nlinks++;
		npending++;
	}
}

/* What depends on time alone. Returns when to look again; the link may be gone. */
static int64_t
timers(struct link *l)
{
	int error = 0;
	socklen_t len = sizeof(error);
	int64_t at;

	switch (l->state) {
	case WAITING:
		if (now >= l->deadline)
			break;
		if (!answered && probing)
			return (l->deadline);
		if (now >= (answered ? l->retry_at : probe_at))
			call(l);
		at = answered ? l->retry_at : probe_at;
		return (l->state == WAITING && at < l->deadline ? at : l->deadline);
	case CALLING:
		if (now >= l->deadline)
			break;
		return (l->deadline);
	case OPEN:
		/* The client isn't read while the guest takes nothing, and the guest isn't after its end. */
		if (l->in.len == 0 && !(l->out.shut && !l->in.shut)) {
			l->check_at = 0;
			return (INT64_MAX);
		}
		if (l->check_at == 0)
			l->check_at = now + CHECK_EVERY;
		if (now >= l->check_at) {
			l->check_at = now + CHECK_EVERY;
			if (getsockopt(l->client, SOL_SOCKET, SO_ERROR, &error, &len) == 0 && error != 0) {
				link_free(l, true);
				return (INT64_MAX);
			}
			if (l->out.shut && !l->in.shut && closed(l->guest)) {
				guest_gone(l);
				settle(l);
				return (l->deadline);
			}
		}
		return (l->check_at);
	case DISCARDING:
		if (now >= l->deadline) {
			link_free(l, false);
			return (INT64_MAX);
		}
		return (l->deadline);
	}
	link_free(l, true);
	return (INT64_MAX);
}

static int
want(struct pollfd *p, int *n, int fd, bool in, bool out)
{
	if (fd < 0 || (!in && !out))
		return (-1);
	p[*n] = (struct pollfd) { .fd = fd, .events = (short)((in ? POLLIN : 0) | (out ? POLLOUT : 0)) };
	return ((*n)++);
}

static void *
publish_thread(void *unused)
{
	static struct pollfd p[MOST_PORTS + 2 * MOST_LINKS];
	struct link *l, *next;

#ifdef __APPLE__
	pthread_setname_np("ports");
#endif
	for (;;) {
		int64_t wake = INT64_MAX, at;
		bool room;
		int n = 0, i;

		now = now_ms();
		TAILQ_FOREACH_SAFE(l, &links, next, next)
			if ((at = timers(l)) < wake)
				wake = at;

		room = nlinks < MOST_LINKS && npending < MOST_CALLS;
		if (room && now < accept_after) {
			room = false;
			if (accept_after < wake)
				wake = accept_after;
		}
		for (i = 0; i < nports; i++)
			p[n++] = (struct pollfd) { .fd = room ? ports[i].fd : -1, .events = POLLIN };
		TAILQ_FOREACH(l, &links, next) {
			/* The client's first bytes needn't wait for an agent that is known to be there. */
			bool to_guest = l->state == OPEN || (l->state == CALLING && answered);
			bool discard = l->state == DISCARDING;

			l->client_slot = want(p, &n, l->client, discard || (to_guest && !l->in.ended && l->in.len == 0),
					      l->out.len > 0);
			l->guest_slot = want(p, &n, l->guest, l->state == CALLING || (l->state == OPEN && !l->out.ended &&
					     l->out.len == 0), l->in.len > 0);
		}
		n = poll(p, (nfds_t)n, wake == INT64_MAX ? -1 : wake <= now ? 0 : (int)(wake - now));
		if (n < 0 && errno != EINTR)
			(void)poll(NULL, 0, ACCEPT_PAUSE);
		if (n <= 0)
			continue;
		now = now_ms();
		TAILQ_FOREACH_SAFE(l, &links, next, next) {
			short client = l->client_slot < 0 ? 0 : p[l->client_slot].revents;
			short guest = l->guest_slot < 0 ? 0 : p[l->guest_slot].revents;

			if (client != 0 || guest != 0)
				serve(l, client, guest);
		}
		for (i = 0; i < nports; i++)
			if (p[i].revents != 0)
				accept_clients(&ports[i]);
	}
	return (unused);
}

int
publish_start(const char *vsock_dir, uint32_t guest_cid)
{
	struct rlimit files;
	pthread_t thread;

	device.sun_family = AF_UNIX;
	if ((size_t)snprintf(device.sun_path, sizeof(device.sun_path), "%s/connect", vsock_dir) >= sizeof(device.sun_path))
		return (-1);
	cid = guest_cid;
	if (getrlimit(RLIMIT_NOFILE, &files) == 0 && files.rlim_cur < WANT_FILES) {
		files.rlim_cur = files.rlim_max < WANT_FILES ? files.rlim_max : WANT_FILES;
		(void)setrlimit(RLIMIT_NOFILE, &files);
	}
	return (pthread_create(&thread, NULL, publish_thread, NULL) == 0 ? 0 : -1);
}
