/* Usage: test_vsock [TEST...]; without arguments all tests run. */
#include "guest_vsock.h"
#include <errno.h>
#include <math.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

#define CID 3
#define PORT_ECHO 1024
#define PORT_COUNT 1025		/* reads to end of file, then answers */
#define PORT_SOURCE 1026	/* struct ask, then that much data */
#define PORT_FORWARD 1027	/* an echo that hosts reach by its own socket */
#define PORT_SLOW 1028		/* like PORT_COUNT, 64 KB every 2 ms */
#define PORT_HOLD 1029		/* reads, never closes until told */
#define PORT_NONE 4000

struct ask { uint64_t len; uint32_t seed; } __attribute__((packed));

#ifndef UVM_VIRTIO_MODERN
TEST_DEVICE(test_pci_de_vsock);
#endif
static struct vm_dev *dev;
static void test_many_open(void);
static char dir[64];
static double scale = 1;	/* for the sanitizers */

/* Guest programs */

static void *
serve(void *arg)
{
	struct gsock *s = arg;
	static _Thread_local char buf[150000];
	long n;

	while ((n = g_recv(s, buf, sizeof(buf))) > 0)
		if (g_send(s, buf, (size_t)n) < 0)
			break;
	g_close(s);
	return (NULL);
}

static void *
serve_count(void *arg)
{
	struct gsock *s = arg;
	static _Thread_local char buf[65536];
	uint64_t total = 0;
	long n;

	while ((n = g_recv(s, buf, sizeof(buf))) > 0) {
		CHECK(pattern_ok(0, total, buf, (size_t)n));
		total += (uint64_t)n;
	}
	g_send(s, &total, sizeof(total));
	g_close(s);
	return (NULL);
}

static void *
serve_slow(void *arg)
{
	struct gsock *s = arg;
	static _Thread_local char buf[65536];
	uint64_t total = 0;
	long n;

	while ((n = g_recv(s, buf, sizeof(buf))) > 0) {
		CHECK(pattern_ok(0, total, buf, (size_t)n));
		total += (uint64_t)n;
		msleep(2);
	}
	g_send(s, &total, sizeof(total));
	g_shutdown_send(s);
	msleep(5);
	g_close(s);
	return (NULL);
}

static void *
serve_source(void *arg)
{
	struct gsock *s = arg;
	static _Thread_local char buf[200000];
	struct ask a;
	size_t got = 0;
	long n;

	while (got < sizeof(a) && (n = g_recv(s, (char *)&a + got, sizeof(a) - got)) > 0)
		got += (size_t)n;
	if (got == sizeof(a))
		for (uint64_t off = 0; off < a.len; off += (uint64_t)n) {
			n = (long)min(a.len - off, sizeof(buf) - off % 1000);
			pattern(a.seed, off, buf, (size_t)n);
			if (g_send(s, buf, (size_t)n) < 0)
				break;
		}
	g_close(s);
	return (NULL);
}

static int held, released;
static void *
serve_hold(void *arg)
{
	struct gsock *s = arg;
	char buf[1000];

	__atomic_fetch_add(&held, 1, __ATOMIC_SEQ_CST);
	while (g_recv(s, buf, sizeof(buf)) > 0)
		;
	__atomic_fetch_add(&released, 1, __ATOMIC_SEQ_CST);
	g_close(s);
	return (NULL);
}

struct service { uint32_t port; void *(*run)(void *); struct gsock *l; int accepts; };
static struct service services[] = {
	{ PORT_ECHO, serve, NULL, 0 }, { PORT_COUNT, serve_count, NULL, 0 },
	{ PORT_SOURCE, serve_source, NULL, 0 }, { PORT_FORWARD, serve, NULL, 0 },
	{ PORT_SLOW, serve_slow, NULL, 0 }, { PORT_HOLD, serve_hold, NULL, 0 },
};

static void *
acceptor(void *arg)
{
	struct service *v = arg;
	struct gsock *s;

	while ((s = g_accept(v->l)) != NULL) {
		pthread_t t;

		__atomic_fetch_add(&v->accepts, 1, __ATOMIC_SEQ_CST);
		CHECK(pthread_create(&t, NULL, v->run, s) == 0);
		pthread_detach(t);
	}
	return (NULL);
}

static void
listen_all(void)
{
	for (size_t i = 0; i < nitems(services); i++) {
		pthread_t t;

		if (services[i].l != NULL)
			continue;
		services[i].l = g_listen(services[i].port, 128);
		CHECK(pthread_create(&t, NULL, acceptor, &services[i]) == 0);
	}
}

static void
up(const struct guest_cfg *cfg)
{
	guest_driver_reset();
	guest_driver_start(cfg);
	listen_all();
}

/* Host programs */

static int
hsocket(const char *name)
{
	struct sockaddr_un un = { .sun_family = AF_UNIX };
	struct timeval tv = { .tv_sec = (long)(8 * scale) };
	int fd = socket(AF_UNIX, SOCK_STREAM, 0);

	CHECK(fd >= 0);
	snprintf(un.sun_path, sizeof(un.sun_path), "%s/%s", dir, name);
	/* Linux waits while the listener's queue is full, macOS refuses. */
	for (int i = 0; connect(fd, (struct sockaddr *)&un, sizeof(un)) != 0; i++) {
		CHECK(errno == ECONNREFUSED && i < 5000);
		close(fd);
		CHECK((fd = socket(AF_UNIX, SOCK_STREAM, 0)) >= 0);
		usleep(1000);
	}
	setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
	setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
	return (fd);
}

static bool
hsend(int fd, const void *buf, size_t len)
{
	while (len > 0) {
		ssize_t n = write(fd, buf, len);

		if (n <= 0) {
			CHECK(errno != EAGAIN);
			return (false);
		}
		buf = (const char *)buf + n;
		len -= (size_t)n;
	}
	return (true);
}

static int
hconnect(uint32_t port)
{
	int fd = hsocket("connect");
	char hello[32];

	snprintf(hello, sizeof(hello), "%08x.%08x\n", CID, port);
	CHECK(hsend(fd, hello, 18));
	return (fd);
}

/* 0 at the end; a reset counts as the end, a timeout as a failure. */
static size_t
hrecv(int fd, void *buf, size_t len)
{
	size_t got = 0;

	while (got < len) {
		ssize_t n = read(fd, (char *)buf + got, len - got);

		if (n < 0 && errno == ECONNRESET)
			n = 0;
		if (n < 0)
			fprintf(stderr, "host read: %s\n", strerror(errno));
		CHECK(n >= 0);
		if (n == 0)
			break;
		got += (size_t)n;
	}
	return (got);
}

static void
check_echo(int fd, size_t len, uint32_t seed)
{
	char out[4096], in[4096];

	CHECK(len <= sizeof(out));
	pattern(seed, 0, out, len);
	CHECK(hsend(fd, out, len));
	CHECK(hrecv(fd, in, len) == len);
	CHECK(memcmp(in, out, len) == 0);
}

static double
cpu_s(void)
{
	struct rusage r;

	getrusage(RUSAGE_SELF, &r);
	return ((double)(r.ru_utime.tv_sec + r.ru_stime.tv_sec) +
		(double)(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6);
}

/* Nothing may spin once everything is quiet. */
static void
check_idle(const char *when)
{
	double c;

	msleep(100);
	c = cpu_s();
	msleep(400);
	c = cpu_s() - c;
	if (c > 0.05)
		fprintf(stderr, "%.0f%% CPU while idle %s\n", c / 0.4 * 100, when);
	CHECK(c <= 0.05);
}

/* Tests */

/* The case from the field: the client connects long before the driver is up,
 * and the driver posts RX buffers some time before the kernel can answer. */
static void
test_early_client(void)
{
	struct guest_cfg cfg = guest_default;
	double t;
	int fd;

	guest_driver_reset();
	fd = hconnect(PORT_ECHO);
	msleep(1500);
	listen_all();
	cfg.register_delay_ms = 30;
	t = now_s();
	guest_driver_start(&cfg);
	check_echo(fd, 100, 1);
	t = now_s() - t;
	printf("  answer %.0f ms after the driver started (it registers after %d ms)\n",
	       t * 1e3, cfg.register_delay_ms);
	CHECK(STAT(guest_stats.dropped) > 0);
	CHECK(STAT(services[0].accepts) == 1);
	check_echo(fd, 4000, 2);
	close(fd);
}

static void
test_early_client_gone(void)
{
	int before = STAT(services[0].accepts), fd[20];

	guest_driver_reset();
	for (size_t i = 0; i < nitems(fd); i++) {
		fd[i] = hconnect(PORT_ECHO);
		CHECK(hsend(fd[i], "hello", 5));
	}
	/* One shut down its sending side only and still waits. */
	shutdown(fd[0], SHUT_WR);
	for (size_t i = 1; i < nitems(fd); i++)
		close(fd[i]);
	guest_driver_start(&guest_default);
	char buf[10];
	CHECK(hrecv(fd[0], buf, 10) == 5);
	msleep(50);
	CHECK(STAT(services[0].accepts) == before + 1);
	close(fd[0]);
}

static void
test_no_listener(void)
{
	double t = now_s();
	char c;
	int fd;

	up(&guest_default);
	fd = hconnect(PORT_NONE);
	CHECK(hrecv(fd, &c, 1) == 0);
	t = now_s() - t;
	printf("  refused after %.1f ms\n", t * 1e3);
	CHECK(t < 0.5 * scale);
	close(fd);
}

/* The driver runs but the guest never answers. */
static void
test_no_answer(void)
{
	struct guest_cfg cfg = guest_default;
	double t;
	char c;
	int fd;

	guest_driver_reset();
	fd = hconnect(PORT_ECHO);
	cfg.register_delay_ms = -1;
	guest_driver_start(&cfg);
	t = now_s();
	CHECK(hrecv(fd, &c, 1) == 0);
	t = now_s() - t;
	printf("  given up after %.2f s\n", t);
	CHECK(t > 4.5 && t < 6);
	close(fd);
	check_idle("after giving up");
}

static void
test_no_rx_buffers(void)
{
	struct guest_cfg cfg = guest_default;
	double t;
	char c;
	int fd;

	guest_driver_reset();
	fd = hconnect(PORT_ECHO);
	cfg.rx_bufs = 0;
	guest_driver_start(&cfg);
	check_idle("without RX buffers");
	t = now_s();
	CHECK(hrecv(fd, &c, 1) == 0);
	CHECK(now_s() - t < 6);
	close(fd);
}

static void
test_latency(void)
{
	int fd, n = 3000;
	unsigned long irqs, kicks;
	double t;

	up(&guest_default);
	fd = hconnect(PORT_ECHO);
	check_echo(fd, 10, 0);
	irqs = STAT(dev->irqs);
	kicks = STAT(dev->notifies);
	t = now_s();
	for (int i = 0; i < n; i++)
		check_echo(fd, 64, (uint32_t)i);
	t = now_s() - t;
	printf("  %.0f us per round trip, %.2f interrupts, %.2f notifications\n",
	       t / n * 1e6, (double)(STAT(dev->irqs) - irqs) / n,
	       (double)(STAT(dev->notifies) - kicks) / n);
	close(fd);
}

static void
to_guest(uint32_t port, uint64_t len)
{
	static char buf[300000];
	uint64_t total;
	int fd = hconnect(port);

	for (uint64_t off = 0; off < len;) {
		size_t c = min(len - off, sizeof(buf));

		pattern(0, off, buf, c);
		CHECK(hsend(fd, buf, c));
		off += c;
	}
	/* The half close that ends a command's standard input. */
	shutdown(fd, SHUT_WR);
	CHECK(hrecv(fd, &total, sizeof(total)) == sizeof(total));
	CHECK(total == len);
	CHECK(hrecv(fd, buf, 1) == 0);
	close(fd);
}

static void
from_guest(uint64_t len, int slow_ms)
{
	static char buf[300000];
	struct ask a = { len, 7 };
	int fd = hconnect(PORT_SOURCE);

	CHECK(hsend(fd, &a, sizeof(a)));
	for (uint64_t off = 0; off < len;) {
		size_t n = hrecv(fd, buf, min(len - off, sizeof(buf)));

		CHECK(n > 0);
		CHECK(pattern_ok(a.seed, off, buf, n));
		off += n;
		if (slow_ms > 0)
			msleep(slow_ms);
	}
	CHECK(hrecv(fd, buf, 1) == 0);
	close(fd);
}

static void
test_bulk(void)
{
	/* irq -1: the run's default mode; a LINE row needs the line, see vm_has_line(). */
	static const struct { uint32_t tx_seg, rx_size; int bufs; bool split;
		int irq; uint16_t ring; } v[] = {
		{ 4096, 4096, 128, false, -1, 0 },
		{ 2048, 65536 + 44, 32, false, -1, 0 },
		{ 512, 1500, 100, true, IRQ_LINE, 0 },
		{ 16384, 16384 + 44, 8, true, IRQ_LINE, 0 },
		{ 512, 1500, 100, true, -1, 0 },
		{ 65536, 45, 200, false, -1, 0 },
#ifdef UVM_VIRTIO_MODERN	/* legacy virtio can't choose the ring size */
		{ 1024, 1500, 60, true, -1, 128 },
		{ 16384, 16384 + 44, 8, true, -1, 16 },
#endif
	};
	uint64_t len = (uint64_t)((200u << 20) / scale);

	for (size_t i = 0; i < nitems(v); i++) {
		struct guest_cfg cfg = guest_default;
		unsigned long irqs;
		uint64_t l = v[i].rx_size < 100 ? len / 200 : len;
		double t, t2;

		if (v[i].irq == IRQ_LINE && !vm_has_line(dev)) {
			printf("  tx_seg %5u rx_size %5u: not in this run, it has no line\n",
			       v[i].tx_seg, v[i].rx_size);
			continue;
		}
		cfg.tx_seg = v[i].tx_seg;
		cfg.rx_size = v[i].rx_size;
		cfg.rx_bufs = v[i].bufs;
		cfg.rx_split = v[i].split;
		if (v[i].irq >= 0)
			cfg.irq_mode = (enum irq_mode)v[i].irq;
		cfg.ring = v[i].ring;
		up(&cfg);
		irqs = STAT(dev->irqs);
		t = now_s();
		to_guest(PORT_COUNT, l + i);
		t = now_s() - t;
		t2 = now_s();
		from_guest(len + i, 0);
		t2 = now_s() - t2;
		printf("  tx_seg %5u rx_size %5u: in %.0f MB/s, out %.0f MB/s, "
		       "%lu interrupts\n", v[i].tx_seg, v[i].rx_size,
		       (double)l / t / 1e6, (double)len / t2 / 1e6,
		       STAT(dev->irqs) - irqs);
	}
}

/* What the window alone allows when a round trip takes long. */
static void
test_window(void)
{
	struct guest_cfg cfg = guest_default;
	uint64_t len = 64 << 20;
	double t, t2;

	cfg.irq_delay_us = 1000;
	cfg.rx_size = 65536;
	cfg.rx_bufs = 64;
	up(&cfg);
	t = now_s();
	to_guest(PORT_COUNT, len);
	t = now_s() - t;
	t2 = now_s();
	from_guest(len, 0);
	t2 = now_s() - t2;
	printf("  interrupts 1 ms late: in %.0f MB/s, out %.0f MB/s\n",
	       (double)len / t / 1e6, (double)len / t2 / 1e6);
#ifndef __APPLE__	/* GitHub's Macs differ too much from each other. */
	CHECK((double)len / t2 / 1e6 * scale > 150);
#endif
}

static void
test_slow_readers(void)
{
	up(&guest_default);
	to_guest(PORT_SLOW, 20 << 20);
	from_guest(20 << 20, 1);
}

static void *
parallel_client(void *arg)
{
	uint32_t id = (uint32_t)(uintptr_t)arg, seed = id * 977;
	struct pollfd p;
	size_t len, sent = 0, got = 0;
	char out[8192], in[8192];

	for (int round = 0; round < 6; round++) {
		int fd = hconnect(id % 2 ? PORT_ECHO : PORT_FORWARD);

		len = (id * 7919 + (uint32_t)round * 104729) %
			(size_t)(2000000 / scale) + 1;
		sent = got = 0;
		while (got < len) {
			p = (struct pollfd) { .fd = fd, .events =
				(short)(POLLIN | (sent < len ? POLLOUT : 0)) };
			CHECK(poll(&p, 1, (int)(20000 * scale)) == 1);
			if ((p.revents & POLLOUT) && sent < len) {
				size_t c = min(len - sent, sizeof(out));
				ssize_t n;

				pattern(seed, sent, out, c);
				n = send(fd, out, c, MSG_DONTWAIT);
				if (n > 0)
					sent += (size_t)n;
				if (sent == len)
					shutdown(fd, SHUT_WR);
			}
			if (p.revents & POLLIN) {
				ssize_t n = read(fd, in, sizeof(in));

				CHECK(n > 0);
				CHECK(pattern_ok(seed, got, in, (size_t)n));
				got += (size_t)n;
			}
		}
		CHECK(hrecv(fd, in, 1) == 0);
		close(fd);
	}
	return (NULL);
}

static void
test_parallel(void)
{
	pthread_t t[50];

	up(&guest_default);
	for (size_t i = 0; i < nitems(t); i++)
		CHECK(pthread_create(&t[i], NULL, parallel_client,
				     (void *)(uintptr_t)i) == 0);
	for (size_t i = 0; i < nitems(t); i++)
		pthread_join(t[i], NULL);
	check_idle("after 300 parallel connections");
}

static void
test_churn(void)
{
	int n = (int)(3000 / scale);
	double t;

	up(&guest_default);
	t = now_s();
	for (int i = 0; i < n; i++) {
		int fd = hconnect(PORT_ECHO);

		check_echo(fd, 20, (uint32_t)i);
		if (i % 3 == 0) {
			char c;

			shutdown(fd, SHUT_WR);
			CHECK(hrecv(fd, &c, 1) == 0);
		}
		close(fd);
	}
	printf("  %.0f us per connection\n", (now_s() - t) / n * 1e6);
}

/*
 * Hundreds of connections in each direction, all open and talking at the same
 * time, then closed at once.
 */
#define CROWD 450
#define PORT_CROWD 1300
static int crowd_open, crowd_go, crowd_refused, crowd_reset;
static double crowd_end;
static unsigned long crowd_trips, crowd_slowest_ms;

static void
crowd_wait(void)
{
	STAT_ADD(crowd_open, 1);
	while (!__atomic_load_n(&crowd_go, __ATOMIC_ACQUIRE))
		msleep(5);
}

static size_t
crowd_message(unsigned *seed, char *out)
{
	size_t len = 1 + (size_t)rand_r(seed) % (rand_r(seed) % 8 == 0 ? 3000 : 100);

	usleep((useconds_t)rand_r(seed) % 10000);
	pattern(*seed, 0, out, len);
	return (len);
}

static void
crowd_trip(double start)
{
	unsigned long ms = (unsigned long)((now_s() - start) * 1e3);

	STAT_ADD(crowd_trips, 1);
	if (ms > STAT(crowd_slowest_ms))
		__atomic_store_n(&crowd_slowest_ms, ms, __ATOMIC_RELAXED);
}

static void *
crowd_from_host(void *arg)
{
	unsigned seed = (unsigned)(uintptr_t)arg;
	char out[3000], in[3000];
	int fd;

	/* The guest's listener takes 128 at a time and resets the others. */
	while (fd = hconnect(PORT_ECHO), !hsend(fd, "x", 1) || hrecv(fd, in, 1) != 1) {
		STAT_ADD(crowd_reset, 1);
		close(fd);
		msleep(10);
	}
	crowd_wait();
	while (now_s() < crowd_end) {
		size_t len = crowd_message(&seed, out);
		double start = now_s();

		CHECK(hsend(fd, out, len) && hrecv(fd, in, len) == len && memcmp(in, out, len) == 0);
		crowd_trip(start);
	}
	close(fd);
	return (NULL);
}

static void *
crowd_from_guest(void *arg)
{
	unsigned seed = 10000 + (unsigned)(uintptr_t)arg;
	char out[3000], in[3000];
	struct gsock *s;
	int err;

	while (s = g_connect(PORT_CROWD, &err), err != 0) {
		STAT_ADD(crowd_refused, 1);
		g_close(s);
		msleep(10);
	}
	crowd_wait();
	while (now_s() < crowd_end) {
		size_t len = crowd_message(&seed, out), got = 0;
		double start = now_s();
		long n;

		CHECK(g_send(s, out, len) == (long)len);
		for (; got < len; got += (size_t)n)
			CHECK((n = g_recv(s, in + got, len - got)) > 0);
		CHECK(memcmp(in, out, len) == 0);
		crowd_trip(start);
	}
	g_close(s);
	return (NULL);
}

/* The host's service for the guest's connections, a single thread. */
static void *
crowd_service(void *arg)
{
	int l = *(int *)arg, left = CROWD;
	struct pollfd p[1 + CROWD] = { { .fd = l, .events = POLLIN } };
	char buf[4096];
	int n = 1;

	while (left > 0) {
		CHECK(poll(p, (nfds_t)n, -1) > 0);
		for (int i = 1; i < n; i++) {
			if (p[i].revents == 0)
				continue;
			ssize_t k = read(p[i].fd, buf, sizeof(buf));

			if (k > 0) {
				CHECK(hsend(p[i].fd, buf, (size_t)k));
				continue;
			}
			close(p[i].fd);
			p[i].fd = -1;
			left--;
		}
		if (p[0].revents != 0) {
			CHECK(n <= CROWD);
			p[n] = (struct pollfd) { .fd = accept(l, NULL, NULL), .events = POLLIN };
			CHECK(p[n++].fd >= 0);
		}
	}
	return (NULL);
}

static void
test_crowd(void)
{
	struct sockaddr_un un = { .sun_family = AF_UNIX };
	pthread_t t[2 * CROWD], service;
	struct guest_cfg cfg = guest_default;
	int l = socket(AF_UNIX, SOCK_STREAM, 0);

	cfg.rx_bufs = 128;
	up(&cfg);
	snprintf(un.sun_path, sizeof(un.sun_path), "%s/00000002.%08x", dir, PORT_CROWD);
	/* What macOS allows at most. */
	CHECK(bind(l, (struct sockaddr *)&un, sizeof(un)) == 0 && listen(l, 128) == 0);
	CHECK(pthread_create(&service, NULL, crowd_service, &l) == 0);
	for (size_t i = 0; i < nitems(t); i++)
		CHECK(pthread_create(&t[i], NULL, i % 2 ? crowd_from_guest : crowd_from_host, (void *)(uintptr_t)i) == 0);
	while (STAT(crowd_open) < 2 * CROWD)
		msleep(5);
	crowd_end = now_s() + 3;
	__atomic_store_n(&crowd_go, 1, __ATOMIC_RELEASE);
	for (size_t i = 0; i < nitems(t); i++)
		pthread_join(t[i], NULL);
	pthread_join(service, NULL);
	printf("  %d open at once (tries refused by the host %d, by the guest %d), %lu round trips, the slowest %lu ms\n",
	       2 * CROWD, crowd_refused, crowd_reset, crowd_trips, crowd_slowest_ms);
	close(l);
	unlink(un.sun_path);
	check_idle("after a crowd");
	/* There is room for as many again. */
	test_many_open();
}

/* 1024 is the device's limit; past it clients are hung up on. */
static void
test_many_open(void)
{
	static int fd[1100];
	int last;

	guest_driver_reset();
	for (size_t i = 0; i < nitems(fd); i++) {
		char hello[32];

		fd[i] = hsocket("connect");
		snprintf(hello, sizeof(hello), "%08x.%08x\n", CID, PORT_NONE);
		(void)!send(fd[i], hello, 18, MSG_NOSIGNAL);
	}
	check_idle("with 1024 clients waiting");
	guest_driver_start(&guest_default);
	for (size_t i = 0; i < nitems(fd); i++) {
		char c;

		CHECK(hrecv(fd[i], &c, 1) == 0);
		close(fd[i]);
	}
	last = hconnect(PORT_ECHO);
	check_echo(last, 10, 3);
	close(last);
}

static void
test_reset(void)
{
	int open_fd[10], waiting, fd;
	char c;

	for (int round = 0; round < 5; round++) {
		up(&guest_default);
		for (size_t i = 0; i < nitems(open_fd); i++) {
			open_fd[i] = hconnect(i % 2 ? PORT_ECHO : PORT_SOURCE);
			if (i % 2) {
				check_echo(open_fd[i], 100, 1);
			} else {
				struct ask a = { 1ull << 40, 1 };
				hsend(open_fd[i], &a, sizeof(a));
			}
		}
		msleep(20 + round * 7);
		guest_driver_reset();
		waiting = hconnect(PORT_ECHO);
		for (size_t i = 0; i < nitems(open_fd); i++) {
			while (hrecv(open_fd[i], &c, 1) == 1 && i % 2 == 0) {
				static char sink[1 << 20];
				(void)!read(open_fd[i], sink, sizeof(sink));
			}
			close(open_fd[i]);
		}
		guest_driver_start(&guest_default);
		check_echo(waiting, 200, 9);
		close(waiting);
		fd = hconnect(PORT_ECHO);
		check_echo(fd, 200, 8);
		close(fd);
	}
	check_idle("after resets");
}

/* A guest reset while the REQUEST is on its way. */
static void
test_reset_connecting(void)
{
	struct guest_cfg cfg = guest_default;
	int fd;

	guest_driver_reset();
	fd = hconnect(PORT_ECHO);
	cfg.register_delay_ms = -1;
	guest_driver_start(&cfg);
	msleep(100);
	guest_driver_reset();
	guest_driver_start(&guest_default);
	check_echo(fd, 100, 4);
	close(fd);
}

static void
test_guest_connects(void)
{
	struct sockaddr_un un = { .sun_family = AF_UNIX };
	char buf[1000];
	struct gsock *s;
	int l, fd, err;

	up(&guest_default);
	s = g_connect(1234, &err);
	CHECK(err != 0);
	g_close(s);

	snprintf(un.sun_path, sizeof(un.sun_path), "%s/00000002.%08x", dir, 1234);
	unlink(un.sun_path);
	l = socket(AF_UNIX, SOCK_STREAM, 0);
	CHECK(bind(l, (struct sockaddr *)&un, sizeof(un)) == 0 && listen(l, 5) == 0);
	for (int i = 0; i < 20; i++) {
		s = g_connect(1234, &err);
		CHECK(err == 0);
		CHECK((fd = accept(l, NULL, NULL)) >= 0);
		CHECK(g_send(s, "from the guest", 14) == 14);
		CHECK(hrecv(fd, buf, 14) == 14 && memcmp(buf, "from the guest", 14) == 0);
		CHECK(hsend(fd, "from the host", 13));
		CHECK(g_recv(s, buf, 100) == 13 && memcmp(buf, "from the host", 13) == 0);
		if (i % 2) {
			g_shutdown_send(s);
			CHECK(hrecv(fd, buf, 1) == 0);
			CHECK(hsend(fd, "more", 4));
			CHECK(g_recv(s, buf, 100) == 4);
			close(fd);
			CHECK(g_recv(s, buf, 100) == 0);
			g_close(s);
		} else {
			g_close(s);
			CHECK(hrecv(fd, buf, 1) == 0);
			close(fd);
		}
	}
	close(l);
	unlink(un.sun_path);
}

/* Everybody sends to a slow guest as much as it takes: a new connection mustn't wait until all had their turn. */
static int push_stop;

static void *
push(void *arg)
{
	char data[65536];
	int fd = hconnect(PORT_COUNT);

	(void)arg;
	for (uint64_t off = 0; !STAT(push_stop); off += sizeof(data)) {
		pattern(0, off, data, sizeof(data));
		if (!hsend(fd, data, sizeof(data)))
			break;
	}
	close(fd);
	return (NULL);
}

static void
test_connect_in_traffic(void)
{
	struct sockaddr_un un = { .sun_family = AF_UNIX };
	struct guest_cfg cfg = guest_default;
	double slowest_out = 0, slowest_in = 0, t;
	pthread_t threads[80];
	struct gsock *s;
	int l, fd, err;
	char c;

	cfg.rx_bufs = 32;
	cfg.irq_delay_us = 5000;
	up(&cfg);
	snprintf(un.sun_path, sizeof(un.sun_path), "%s/00000002.%08x", dir, 1235);
	l = socket(AF_UNIX, SOCK_STREAM, 0);
	CHECK(bind(l, (struct sockaddr *)&un, sizeof(un)) == 0 && listen(l, 5) == 0);
	push_stop = 0;
	for (size_t i = 0; i < nitems(threads); i++)
		CHECK(pthread_create(&threads[i], NULL, push, NULL) == 0);
	msleep(1000);
	for (int i = 0; i < 10; i++) {
		t = now_s();
		s = g_connect(1235, &err);
		CHECK(err == 0 && (fd = accept(l, NULL, NULL)) >= 0);
		slowest_out = fmax(slowest_out, now_s() - t);
		g_close(s);
		close(fd);
		t = now_s();
		fd = hconnect(PORT_ECHO);
		CHECK(hsend(fd, "x", 1) && hrecv(fd, &c, 1) == 1);
		slowest_in = fmax(slowest_in, now_s() - t);
		close(fd);
	}
	__atomic_store_n(&push_stop, 1, __ATOMIC_RELAXED);
	for (size_t i = 0; i < nitems(threads); i++)
		pthread_join(threads[i], NULL);
	printf("  beside %zu streams: at most %.0f ms to connect from the guest, %.0f ms from the host with an echo\n", nitems(threads),
	       slowest_out * 1e3, slowest_in * 1e3);
	CHECK(slowest_out < 0.15 * scale);
	close(l);
	unlink(un.sun_path);
}

/* Output that the guest sent before it closed must reach a slow client. */
static void
test_output_after_close(void)
{
	static char buf[400000];
	struct ask a = { sizeof(buf), 3 };
	int fd;

	up(&guest_default);
	fd = hconnect(PORT_SOURCE);
	CHECK(hsend(fd, &a, sizeof(a)));
	msleep(300);
	CHECK(hrecv(fd, buf, sizeof(buf)) == sizeof(buf));
	CHECK(pattern_ok(3, 0, buf, sizeof(buf)));
	CHECK(hrecv(fd, buf, 1) == 0);
	close(fd);
}

/* `command | head`: the client leaves while output is still buffered. */
static void
test_client_leaves(void)
{
	struct ask a = { 700000, 3 };
	unsigned long msgs;
	char c;
	int fd;

	up(&guest_default);
	for (int i = 0; i < 5; i++) {
		fd = hconnect(PORT_SOURCE);
		a.len = i % 2 ? 1ull << 40 : 700000;
		CHECK(hsend(fd, &a, sizeof(a)));
		CHECK(hrecv(fd, &c, 1) == 1);
		msleep(100);
		close(fd);
	}
	msleep(50);
	msgs = STAT(guest_stats.rx_msgs);
	check_idle("after clients left");
	CHECK(STAT(guest_stats.rx_msgs) - msgs < 10);
	fd = hconnect(PORT_ECHO);
	check_echo(fd, 100, 5);
	close(fd);
}

/* A client that closes, also after a half close, ends the guest's reads. */
static void
test_client_gone_told(void)
{
	int fd[3];
	char c;

	up(&guest_default);
	__atomic_store_n(&held, 0, __ATOMIC_SEQ_CST);
	__atomic_store_n(&released, 0, __ATOMIC_SEQ_CST);
	for (int i = 0; i < 3; i++) {
		fd[i] = hconnect(PORT_HOLD);
		CHECK(hsend(fd[i], "x", 1));
	}
	msleep(100);
	CHECK(STAT(held) == 3 && STAT(released) == 0);
	close(fd[0]);
	shutdown(fd[1], SHUT_WR);
	msleep(100);
	CHECK(STAT(released) == 2);
	CHECK(hrecv(fd[1], &c, 1) == 0);
	close(fd[1]);
	close(fd[2]);
	msleep(100);
	CHECK(STAT(released) == 3);
}

/* One silent client must not hold up the others. */
static void
test_bad_hellos(void)
{
	static const char * const bad[] = {
		"00000003 00000400\n", "00000003.00000400x", "00000004.00000400\n",
		"zzzzzzzz.00000400\n", "GET / HTTP/1.1\r\n\r\n", "0x000003.00000400",
	};
	int silent, half, fd;
	char c;

	up(&guest_default);
	silent = hsocket("connect");
	half = hsocket("connect");
	CHECK(hsend(half, "00000003.0", 10));
	fd = hconnect(PORT_ECHO);
	check_echo(fd, 100, 5);
	check_idle("with a silent client");
	CHECK(hsend(half, "0000400\nABC", 11));
	CHECK(hrecv(half, &c, 1) == 1 && c == 'A');
	for (size_t i = 0; i < nitems(bad); i++) {
		int b = hsocket("connect");

		(void)!send(b, bad[i], strlen(bad[i]), MSG_NOSIGNAL);
		shutdown(b, SHUT_WR);
		CHECK(hrecv(b, &c, 1) == 0);
		close(b);
	}
	close(half);
	close(silent);
	close(fd);
}

#ifndef UVM_VIRTIO_MODERN
/* The device's guest_forwards option: pci_start() can't pass it on Apple silicon. */
static void
test_forward(void)
{
	int fd;

	up(&guest_default);
	fd = hsocket("guest.00000403");
	check_echo(fd, 100, 5);
	close(fd);
}
#endif

static void
raw(uint16_t op, uint32_t sport, uint32_t dport, uint32_t len, uint16_t type,
    uint64_t src, uint64_t dst)
{
	guest_raw_msg((struct vsock_hdr) { .src_cid = src, .dst_cid = dst,
		.src_port = sport, .dst_port = dport, .len = len, .type = type,
		.op = op, .buf_alloc = 1000, .fwd_cnt = 77 }, NULL, 0);
}

/* None of this may take the VMM down; a sane guest works afterwards. */
static void
test_malformed(void)
{
	struct guest_cfg cfg = guest_default;
	unsigned long msgs;
	uint64_t page;
	struct gseg seg[200];
	int fd;

	up(&guest_default);
	fd = hconnect(PORT_ECHO);
	check_echo(fd, 10, 1);
	msgs = STAT(guest_stats.rx_msgs);
	for (uint16_t op = 0; op < 12; op++) {
		raw(op, 5000, 6000, 0, 1, CID, 2);
		raw(op, 5000, 6000, 0, 2, CID, 2);
		raw(op, 5000, 6000, 0, 1, 99, 2);
		raw(op, 5000, 6000, 0, 1, CID, 9);
	}
	msleep(100);
	CHECK(STAT(guest_stats.rx_msgs) - msgs == 11 * 4);
	/* A length beyond the chain, and a chain of tiny pieces. */
	page = vm_alloc(4096);
	struct vsock_hdr h = { .src_cid = CID, .dst_cid = 2, .src_port = 1,
		.dst_port = 2, .len = 0x7fffffff, .type = 1, .op = OP_RW };
	memcpy(vm_ram + page, &h, sizeof(h));
	seg[0] = (struct gseg) { page, sizeof(h), false };
	CHECK(guest_raw_tx(seg, 1));
	for (uint32_t i = 0; i < 200; i++)
		seg[i] = (struct gseg) { page + i, 1, false };
	CHECK(guest_raw_tx(seg, 200));
	msleep(20);
	seg[0].len = 0;
	CHECK(guest_raw_tx(seg, 1));
	seg[0].len = 20;
	CHECK(guest_raw_tx(seg, 1));
	check_echo(fd, 10, 2);
	close(fd);

	/* More messages that need an answer than any buffer can hold. */
	cfg.rx_bufs = 0;
	up(&cfg);
	for (int i = 0; i < 5000; i++)
		raw(OP_RW, 7000, 7000 + (uint32_t)i, 0, 1, CID, 2);
	check_idle("with answers stuck");

	/* A bad address, a bad descriptor index, a wild available index. */
	for (int i = 0; i < 3; i++) {
		char c;

		up(&guest_default);
		fd = hconnect(PORT_ECHO);
		check_echo(fd, 10, 2);
		seg[0] = (struct gseg) { i ? page : 1ull << 40, 100, false };
		if (i == 1)
			guest_txq.avail->va_ring[guest_txq.avail_idx % 256] = 999;
		if (i > 0) {
			__atomic_store_n(&guest_txq.avail->va_idx, (uint16_t)
				(guest_txq.avail_idx + (i == 1 ? 1 : 5000)),
				__ATOMIC_RELEASE);
			vio_notify(dev, 1);
		} else {
			CHECK(guest_raw_tx(seg, 1));
		}
		CHECK(hrecv(fd, &c, 1) == 0);
		close(fd);
		check_idle("after a bad queue");
	}
	vio_misuse_running(dev);
	guest_driver_reset();
	vio_misuse_reset(dev);
	up(&guest_default);
	fd = hconnect(PORT_ECHO);
	check_echo(fd, 10, 3);
	close(fd);
}

/* Until the guest is heard, slow interrupt handling makes the device repeat a REQUEST. */
static void
test_repeated_request(void)
{
	struct guest_cfg cfg = guest_default;
	unsigned long requests, later = 0;
	int before;

	cfg.irq_delay_us = 60000;
	up(&cfg);
	before = STAT(services[0].accepts);
	requests = STAT(guest_stats.requests);
	for (int i = 0; i < 5; i++) {
		if (i == 1)
			later = STAT(guest_stats.requests);
		int fd = hconnect(PORT_ECHO);

		check_echo(fd, 100, (uint32_t)i);
		close(fd);
	}
	msleep(300);
	printf("  5 connections, %lu REQUESTs, %d accepted\n",
	       STAT(guest_stats.requests) - requests, STAT(services[0].accepts) - before);
	CHECK(later - requests > 1);
	CHECK(STAT(guest_stats.requests) - later == 4);
	CHECK(STAT(services[0].accepts) - before == 5);
}

#define T(name) { #name, test_##name }
static const struct { const char *name; void (*run)(void); } tests[] = {
	T(early_client), T(early_client_gone), T(no_listener), T(no_answer),
	T(no_rx_buffers), T(latency), T(bulk), T(window), T(slow_readers),
	T(parallel), T(churn), T(many_open), T(crowd), T(reset), T(reset_connecting),
	T(guest_connects), T(connect_in_traffic), T(output_after_close), T(client_leaves),
	T(client_gone_told), T(bad_hellos),
#ifndef UVM_VIRTIO_MODERN
	T(forward),
#endif
	T(malformed),
	T(repeated_request),
};

int
main(int argc, char **argv)
{
	char opts[200];
	struct rlimit r = { 8192, 8192 };

	setvbuf(stdout, NULL, _IOLBF, 0);
	signal(SIGPIPE, SIG_IGN);
	setrlimit(RLIMIT_NOFILE, &r);
	if (getenv("TEST_SCALE") != NULL)
		scale = atof(getenv("TEST_SCALE"));
	snprintf(dir, sizeof(dir), "/tmp/vsock-test-XXXXXX");
	CHECK(mkdtemp(dir) != NULL);
	if (getenv("TEST_IRQ") != NULL)
		guest_default.irq_mode = strcmp(getenv("TEST_IRQ"), "msi") == 0 ?
			IRQ_MSI : getenv("TEST_LINE") ? IRQ_LINE : IRQ_MSIX;
	guest_default.indirect = getenv("UVM_PCI_INDIRECT") != NULL;
#ifdef UVM_VIRTIO_MODERN
	/* pci_start() builds the device's options itself. */
	CHECK(vm_start(CID, dir) == 0);
	vm_enumerate(MEM + 0x100000);
	dev = &vm;
#else
	snprintf(opts, sizeof(opts), "guest_cid=%d,path=%s,guest_forwards=%d",
		 CID, dir, PORT_FORWARD);
	dev = vm_add_device(DEVICE(test_pci_de_vsock), opts);
	CHECK(dev != NULL);
#endif
	guest_init(dev);
	guest_driver_start(&guest_default);

	for (size_t i = 0; i < nitems(tests); i++) {
		bool wanted = argc < 2;
		double t = now_s();

		for (int k = 1; k < argc; k++)
			wanted |= strcmp(argv[k], tests[i].name) == 0;
		if (!wanted)
			continue;
		printf("%s\n", tests[i].name);
		alarm((unsigned)(120 * scale));
		tests[i].run();
		alarm(0);
		printf("  ok, %.1f s\n", now_s() - t);
	}
	snprintf(opts, sizeof(opts), "rm -rf %s", dir);
	(void)!system(opts);
	printf("vsock: all passed\n");
	return (0);
}
