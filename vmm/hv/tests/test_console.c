/* Usage: test_console [TEST...]; without arguments all tests run. */
#include "testvm.h"
#include <errno.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#define F_MULTIPORT 2
#define BUFS 32
#define BUF_SIZE 2048
#define MAXP 3

struct ctl { uint32_t id; uint16_t event, value; } __attribute__((packed));

extern const void *test_pci_de_vcon;
static char dir[64];
static double scale = 1;

/* A guest whose driver has the ports of one device open and, per port, a
 * stream to send and a stream it received. */
struct gport {
	struct gvq rx, tx;
	uint64_t rx_mem, tx_mem;
	int tx_free[BUFS], nr_tx_free;
	bool echo, exists, host_open;
	char name[65];
	uint8_t *in;
	size_t in_len, in_cap;
};

struct gcon {
	struct vm_dev *dev;
	bool multiport;
	int nports;
	struct gport port[MAXP];
	struct gvq crx, ctx;
	uint64_t cmem;
	pthread_mutex_t mtx;
	pthread_cond_t cond;
	pthread_t irq;
	bool running;
};

static void
post(struct gvq *q, uint64_t mem, int i)
{
	/* Two pieces, so that nothing relies on one descriptor per buffer. */
	struct gseg seg[2] = { { mem + (uint64_t)i * BUF_SIZE, 100, true },
		{ mem + (uint64_t)i * BUF_SIZE + 100, BUF_SIZE - 100, true } };

	CHECK(gvq_add(q, seg, 2, (void *)(uintptr_t)(i + 1)));
}

static void
ctl_out(struct gcon *g, uint32_t id, uint16_t event, uint16_t value)
{
	static int next;
	struct ctl c = { id, event, value };
	uint64_t at = g->cmem + BUFS * BUF_SIZE + (uint64_t)(next++ % 64) * 64;
	struct gseg seg = { at, sizeof(c), false };

	memcpy(vm_ram + at, &c, sizeof(c));
	CHECK(gvq_add(&g->ctx, &seg, 1, (void *)1));
	gvq_kick(&g->ctx);
}

/* mtx held.  Returns what fit. */
static size_t
port_out(struct gport *p, const void *data, size_t len)
{
	size_t done = 0;

	while (done < len && p->nr_tx_free > 0) {
		int i = p->tx_free[--p->nr_tx_free];
		size_t c = min(len - done, (size_t)BUF_SIZE);
		uint64_t at = p->tx_mem + (uint64_t)i * BUF_SIZE;
		struct gseg seg[2] = { { at, (uint32_t)min(c, (size_t)7), false },
			{ at + 7, (uint32_t)(c > 7 ? c - 7 : 0), false } };

		memcpy(vm_ram + at, (const char *)data + done, c);
		CHECK(gvq_add(&p->tx, seg, c > 7 ? 2 : 1, (void *)(uintptr_t)(i + 1)));
		done += c;
	}
	if (done > 0)
		gvq_kick(&p->tx);
	return (done);
}

static void
ctl_in(struct gcon *g, const uint8_t *data, uint32_t len)
{
	struct ctl c;
	struct gport *p;

	CHECK(len >= sizeof(c));
	memcpy(&c, data, sizeof(c));
	CHECK(c.id < (uint32_t)g->nports);
	p = &g->port[c.id];
	switch (c.event) {
	case 1:
		p->exists = true;
		ctl_out(g, c.id, 3, 1);
		break;
	case 6:
		p->host_open = c.value;
		break;
	case 7:
		memcpy(p->name, data + sizeof(c), len - sizeof(c));
		p->name[len - sizeof(c)] = 0;
		break;
	default:
		CHECK(!"unknown control event");
	}
}

static void *
irq_main(void *arg)
{
	struct gcon *g = arg;
	uint32_t len;
	uintptr_t t;

	while (vm_irq_wait(g->dev)) {
		pthread_mutex_lock(&g->mtx);
		if (g->multiport) {
			while ((t = (uintptr_t)gvq_get(&g->crx, &len)) != 0) {
				ctl_in(g, vm_ram + g->cmem + (t - 1) * BUF_SIZE, len);
				post(&g->crx, g->cmem, (int)t - 1);
			}
			gvq_kick(&g->crx);
			while (gvq_get(&g->ctx, &len) != NULL)
				;
		}
		for (int i = 0; i < (g->multiport ? g->nports : 1); i++) {
			struct gport *p = &g->port[i];

			while ((t = (uintptr_t)gvq_get(&p->tx, &len)) != 0)
				p->tx_free[p->nr_tx_free++] = (int)t - 1;
			while ((!p->echo || p->nr_tx_free > 0) &&
			       (t = (uintptr_t)gvq_get(&p->rx, &len)) != 0) {
				uint8_t *b = vm_ram + p->rx_mem + (t - 1) * BUF_SIZE;

				CHECK(len > 0 && len <= BUF_SIZE);
				if (p->echo) {
					CHECK(port_out(p, b, len) == len);
				} else {
					CHECK(p->in_len + len <= p->in_cap);
					memcpy(p->in + p->in_len, b, len);
					p->in_len += len;
				}
				post(&p->rx, p->rx_mem, (int)t - 1);
			}
			gvq_kick(&p->rx);
		}
		pthread_cond_broadcast(&g->cond);
		pthread_mutex_unlock(&g->mtx);
	}
	return (NULL);
}

static void
g_start(struct gcon *g, bool multiport, enum irq_mode mode)
{
	uint32_t caps;

	vm_irq_mode(g->dev, mode);
	vio_write(g->dev, VTCFG_R_STATUS, 1, 0);
	vio_write(g->dev, VTCFG_R_STATUS, 1, VTCFG_STATUS_ACK | VTCFG_STATUS_DRIVER);
	caps = vio_read(g->dev, VTCFG_R_HOSTCAP, 4);
	CHECK(caps == (g->nports > 1 || multiport ? F_MULTIPORT : 0));
	g->multiport = multiport;
	vio_write(g->dev, VTCFG_R_GUESTCAP, 4, multiport ? F_MULTIPORT : 0);
	if (multiport)
		CHECK(vio_read(g->dev, VTCFG_R_CFG0 + 4, 4) == (uint32_t)g->nports);
	pthread_mutex_lock(&g->mtx);
	for (int i = 0; i < (multiport ? g->nports : 1); i++) {
		struct gport *p = &g->port[i];

		if (p->rx_mem == 0) {
			p->rx_mem = vm_alloc(BUFS * BUF_SIZE);
			p->tx_mem = vm_alloc(BUFS * BUF_SIZE);
			p->in_cap = 64 << 20;
			p->in = malloc(p->in_cap);
		}
		p->in_len = 0;
		p->exists = p->host_open = false;
		p->name[0] = 0;
		gvq_setup(&p->rx, g->dev, i == 0 ? 0 : 2 * i + 2);
		gvq_setup(&p->tx, g->dev, i == 0 ? 1 : 2 * i + 3);
		for (int k = 0; k < BUFS; k++) {
			p->tx_free[k] = k;
			post(&p->rx, p->rx_mem, k);
		}
		p->nr_tx_free = BUFS;
	}
	if (multiport) {
		if (g->cmem == 0)
			g->cmem = vm_alloc((BUFS + 2) * BUF_SIZE);
		gvq_setup(&g->crx, g->dev, 2);
		gvq_setup(&g->ctx, g->dev, 3);
		for (int k = 0; k < BUFS; k++)
			post(&g->crx, g->cmem, k);
	}
	vm_irq_shutdown(g->dev, false);
	CHECK(pthread_create(&g->irq, NULL, irq_main, g) == 0);
	g->running = true;
	vio_write(g->dev, VTCFG_R_STATUS, 1, VTCFG_STATUS_ACK |
		  VTCFG_STATUS_DRIVER | VTCFG_STATUS_DRIVER_OK);
	for (int i = 0; i < (multiport ? g->nports : 1); i++)
		gvq_kick(&g->port[i].rx);
	if (multiport) {
		gvq_kick(&g->crx);
		ctl_out(g, 0xffffffff, 0, 1);
	}
	pthread_mutex_unlock(&g->mtx);
}

static void
g_reset(struct gcon *g)
{
	vio_write(g->dev, VTCFG_R_STATUS, 1, 0);
	if (g->running) {
		vm_irq_shutdown(g->dev, true);
		pthread_join(g->irq, NULL);
		g->running = false;
	}
	pthread_mutex_lock(&g->mtx);
	for (int i = 0; i < g->nports; i++) {
		struct gport *p = &g->port[i];

		if (p->rx.gpa == 0)
			continue;
		memset(vm_ram + p->rx.gpa, 0xa5, p->rx.bytes);
		memset(vm_ram + p->tx.gpa, 0xa5, p->tx.bytes);
	}
	msleep(20);
	for (int i = 0; i < g->nports; i++)
		for (size_t k = 0; k < g->port[i].rx.bytes; k++)
			CHECK(vm_ram[g->port[i].rx.gpa + k] == 0xa5 &&
			      vm_ram[g->port[i].tx.gpa + k] == 0xa5);
	pthread_mutex_unlock(&g->mtx);
}

static void
g_write(struct gcon *g, int port, uint32_t seed, uint64_t len)
{
	static uint8_t buf[50000];

	pthread_mutex_lock(&g->mtx);
	for (uint64_t off = 0; off < len;) {
		size_t c = min(len - off, sizeof(buf));

		pattern(seed, off, buf, c);
		c = port_out(&g->port[port], buf, c);
		off += c;
		if (c == 0)
			pthread_cond_wait(&g->cond, &g->mtx);
	}
	pthread_mutex_unlock(&g->mtx);
}

static void
g_wait_in(struct gcon *g, int port, size_t len)
{
	pthread_mutex_lock(&g->mtx);
	while (g->port[port].in_len < len)
		pthread_cond_wait(&g->cond, &g->mtx);
	pthread_mutex_unlock(&g->mtx);
}

static void
g_echo(struct gcon *g, int port, bool on)
{
	pthread_mutex_lock(&g->mtx);
	g->port[port].echo = on;
	pthread_mutex_unlock(&g->mtx);
}

static struct gcon *
g_new(const char *opts, int nports)
{
	struct gcon *g = calloc(1, sizeof(*g));

	g->dev = vm_add_device(test_pci_de_vcon, opts);
	CHECK(g->dev != NULL);
	g->nports = nports;
	pthread_mutex_init(&g->mtx, NULL);
	pthread_cond_init(&g->cond, NULL);
	return (g);
}

/* Host */

static int
hopen(const char *name)
{
	struct sockaddr_un un = { .sun_family = AF_UNIX };
	struct timeval tv = { .tv_sec = (long)(10 * scale) };
	int fd = socket(AF_UNIX, SOCK_STREAM, 0);

	snprintf(un.sun_path, sizeof(un.sun_path), "%s/%s", dir, name);
	CHECK(connect(fd, (struct sockaddr *)&un, sizeof(un)) == 0);
	setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
	setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
	return (fd);
}

static void
hread(int fd, uint32_t seed, uint64_t from, uint64_t len, int slow_ms)
{
	static _Thread_local uint8_t buf[100000];

	for (uint64_t off = 0; off < len;) {
		ssize_t n = read(fd, buf, min(len - off, sizeof(buf)));

		CHECK(n > 0);
		CHECK(pattern_ok(seed, from + off, buf, (size_t)n));
		off += (uint64_t)n;
		if (slow_ms > 0)
			msleep(slow_ms);
	}
}

static void
hwrite(int fd, uint32_t seed, uint64_t len)
{
	static _Thread_local uint8_t buf[100000];

	for (uint64_t off = 0; off < len;) {
		size_t c = min(len - off, sizeof(buf));
		ssize_t n;

		pattern(seed, off, buf, c);
		n = write(fd, buf, c);
		CHECK(n > 0);
		off += (uint64_t)n;
	}
}

static void
check_quiet(int fd)
{
	struct pollfd p = { .fd = fd, .events = POLLIN };

	CHECK(poll(&p, 1, 50) == 0);
}

static void
check_idle(void)
{
	struct rusage a, b;
	double c;

	msleep(50);
	getrusage(RUSAGE_SELF, &a);
	msleep(300);
	getrusage(RUSAGE_SELF, &b);
	c = (double)(b.ru_utime.tv_sec - a.ru_utime.tv_sec + b.ru_stime.tv_sec - a.ru_stime.tv_sec) +
		(double)(b.ru_utime.tv_usec - a.ru_utime.tv_usec + b.ru_stime.tv_usec - a.ru_stime.tv_usec) / 1e6;
	CHECK(c < 0.05);
}

/* Tests */

static struct gcon *plain, *multi;

static void
test_plain(void)
{
	int fd, second, n = 3000;
	uint64_t len = (uint64_t)((60 << 20) / scale);
	double t;
	char c;

	for (int mode = IRQ_INTX; mode <= IRQ_MSI; mode++) {
		/* The client and its data come first and wait for the guest. */
		g_reset(plain);
		fd = hopen("con");
		hwrite(fd, 5, 5000);
		check_idle();
		g_start(plain, false, (enum irq_mode)mode);
		g_wait_in(plain, 0, 5000);
		CHECK(pattern_ok(5, 0, plain->port[0].in, 5000));

		second = hopen("con");
		CHECK(read(second, &c, 1) == 0);
		close(second);

		g_write(plain, 0, 1, 300);
		hread(fd, 1, 0, 300, 0);

		g_echo(plain, 0, true);
		t = now_s();
		for (int i = 0; i < n; i++) {
			hwrite(fd, (uint32_t)i, 64);
			hread(fd, (uint32_t)i, 0, 64, 0);
		}
		t = now_s() - t;
		printf("  %.0f us per round trip\n", t / n * 1e6);
		g_echo(plain, 0, false);
		close(fd);
	}

	g_reset(plain);
	g_start(plain, false, IRQ_MSI);
	fd = hopen("con");
	t = now_s();
	hwrite(fd, 9, len);
	g_wait_in(plain, 0, len);
	printf("  in %.0f MB/s", (double)len / (now_s() - t) / 1e6);
	CHECK(pattern_ok(9, 0, plain->port[0].in, len));

	pthread_t w;
	struct { int fd; uint64_t len; } a = { fd, len };
	extern void *reader(void *);
	CHECK(pthread_create(&w, NULL, reader, &a) == 0);
	t = now_s();
	g_write(plain, 0, 11, len);
	pthread_join(w, NULL);
	printf(", out %.0f MB/s\n", (double)len / (now_s() - t) / 1e6);
	close(fd);
	check_idle();
}

void *reader(void *);
void *
reader(void *arg)
{
	struct { int fd; uint64_t len; } *a = arg;

	hread(a->fd, 11, 0, a->len, 0);
	return (NULL);
}

/* Without a client the guest never waits, and the last 64 KB stay. */
static void
test_hold(void)
{
	int fd;

	g_reset(plain);
	g_start(plain, false, IRQ_MSI);
	g_write(plain, 0, 3, 1000);
	msleep(20);
	fd = hopen("con");
	hread(fd, 3, 0, 1000, 0);
	check_quiet(fd);
	close(fd);
	msleep(20);

	g_write(plain, 0, 4, 1000001);
	msleep(50);
	fd = hopen("con");
	hread(fd, 4, 1000001 - 65536, 65536, 0);
	check_quiet(fd);

	/* Across a guest reset, with the client still there. */
	g_reset(plain);
	check_quiet(fd);
	g_start(plain, false, IRQ_MSI);
	g_write(plain, 0, 6, 100);
	hread(fd, 6, 0, 100, 0);
	close(fd);
}

static void *
slow_writer(void *arg)
{
	g_write(plain, 0, 8, *(uint64_t *)arg);
	return (NULL);
}

/* With a slow client the guest waits and nothing is lost; if the client then
 * leaves, the guest goes on and the next one gets the last 64 KB. */
static void
test_slow_client(void)
{
	uint64_t len = 5000000;
	pthread_t w;
	int fd;

	g_reset(plain);
	g_start(plain, false, IRQ_MSI);
	fd = hopen("con");
	CHECK(pthread_create(&w, NULL, slow_writer, &len) == 0);
	msleep(100);
	check_idle();
	hread(fd, 8, 0, len, 1);
	pthread_join(w, NULL);

	CHECK(pthread_create(&w, NULL, slow_writer, &len) == 0);
	hread(fd, 8, 0, 1000, 0);
	msleep(50);
	close(fd);
	pthread_join(w, NULL);
	msleep(50);
	fd = hopen("con");
	hread(fd, 8, len - 65536, 65536, 0);
	/* Half closed, it still gets output. */
	shutdown(fd, SHUT_WR);
	msleep(50);
	g_write(plain, 0, 2, 500);
	hread(fd, 2, 0, 500, 0);
	check_idle();
	close(fd);
	fd = hopen("con");
	g_write(plain, 0, 2, 500);
	hread(fd, 2, 0, 500, 0);
	close(fd);
}

static void
wait_for(struct gcon *g, bool *what, bool value)
{
	double t = now_s();

	for (;;) {
		pthread_mutex_lock(&g->mtx);
		bool now = *what;
		pthread_mutex_unlock(&g->mtx);
		if (now == value)
			return;
		CHECK(now_s() - t < 5);
		msleep(1);
	}
}

static void
test_multiport(void)
{
	static const char * const names[] = { "agent", "log", "third" };
	int fd[3];

	for (int round = 0; round < 3; round++) {
		g_reset(multi);
		fd[1] = hopen("log");
		hwrite(fd[1], 1, 100);
		g_start(multi, true, IRQ_MSI);
		wait_for(multi, &multi->port[2].exists, true);
		msleep(50);
		pthread_mutex_lock(&multi->mtx);
		for (int i = 0; i < 3; i++) {
			CHECK(strcmp(multi->port[i].name, names[i]) == 0);
			CHECK(multi->port[i].host_open == (i == 1));
			/* Nothing arrives before the guest opened the port. */
			CHECK(multi->port[i].in_len == 0);
			ctl_out(multi, (uint32_t)i, 6, 1);
		}
		pthread_mutex_unlock(&multi->mtx);
		g_wait_in(multi, 1, 100);
		CHECK(pattern_ok(1, 0, multi->port[1].in, 100));

		fd[0] = hopen("agent");
		fd[2] = hopen("third");
		for (int i = 0; i < 3; i++) {
			wait_for(multi, &multi->port[i].host_open, true);
			g_write(multi, i, (uint32_t)i, 10000);
			g_echo(multi, i, true);
		}
		for (int i = 0; i < 3; i++) {
			hread(fd[i], (uint32_t)i, 0, 10000, 0);
			hwrite(fd[i], 20 + (uint32_t)i, 70000);
			hread(fd[i], 20 + (uint32_t)i, 0, 70000, 0);
			g_echo(multi, i, false);
			close(fd[i]);
			wait_for(multi, &multi->port[i].host_open, false);
		}
	}
	/* A guest that doesn't take the feature gets the first port, plain. */
	g_reset(multi);
	g_start(multi, false, IRQ_MSI);
	g_echo(multi, 0, true);
	fd[0] = hopen("agent");
	hwrite(fd[0], 1, 1000);
	hread(fd[0], 1, 0, 1000, 0);
	close(fd[0]);
	g_echo(multi, 0, false);
}

static void
test_malformed(void)
{
	struct gseg seg = { 1ull << 40, 100, true };
	int fd;

	g_reset(multi);
	g_start(multi, true, IRQ_MSI);
	pthread_mutex_lock(&multi->mtx);
	ctl_out(multi, 77, 3, 1);
	ctl_out(multi, 0, 99, 1);
	ctl_out(multi, 0xffffffff, 6, 1);
	seg = (struct gseg) { multi->cmem, 3, false };
	CHECK(gvq_add(&multi->ctx, &seg, 1, (void *)1));
	gvq_kick(&multi->ctx);
	pthread_mutex_unlock(&multi->mtx);
	msleep(50);
	wait_for(multi, &multi->port[2].exists, true);

	g_reset(plain);
	g_start(plain, false, IRQ_MSI);
	pthread_mutex_lock(&plain->mtx);
	seg = (struct gseg) { 1ull << 40, 100, false };
	CHECK(gvq_add(&plain->port[0].tx, &seg, 1, (void *)1));
	gvq_kick(&plain->port[0].tx);
	pthread_mutex_unlock(&plain->mtx);
	check_idle();
	g_reset(plain);
	g_start(plain, false, IRQ_MSI);
	g_write(plain, 0, 2, 500);
	fd = hopen("con");
	hread(fd, 2, 0, 500, 0);
	close(fd);
}

static void
test_options(void)
{
	char o[200];

	CHECK(vm_add_device(test_pci_de_vcon, "") == NULL);
	CHECK(vm_add_device(test_pci_de_vcon, "name") == NULL);
	snprintf(o, sizeof(o), "a=%s/a,b=%s/b", dir, dir);
	CHECK(vm_add_device(test_pci_de_vcon, o) == NULL);
}

/* What a client sent before it left still arrives when the next one is there. */
static void
test_handover(void)
{
	int fd, next;

	g_reset(plain);
	fd = hopen("con");
	hwrite(fd, 5, 50000);
	msleep(20);
	close(fd);
	next = hopen("con");
	hwrite(next, 7, 1000);
	msleep(50);
	g_start(plain, false, IRQ_MSI);
	g_wait_in(plain, 0, 51000);
	CHECK(pattern_ok(5, 0, plain->port[0].in, 50000));
	CHECK(pattern_ok(7, 0, plain->port[0].in + 50000, 1000));
	g_write(plain, 0, 8, 100);
	hread(next, 8, 0, 100, 0);
	close(next);
}

#define T(name) { #name, test_##name }
static const struct { const char *name; void (*run)(void); } tests[] = {
	T(plain), T(hold), T(handover), T(slow_client), T(multiport), T(malformed), T(options),
};

int
main(int argc, char **argv)
{
	char o[300];

	setvbuf(stdout, NULL, _IOLBF, 0);
	signal(SIGPIPE, SIG_IGN);
	if (getenv("TEST_SCALE") != NULL)
		scale = atof(getenv("TEST_SCALE"));
	snprintf(dir, sizeof(dir), "/tmp/vcon-test-XXXXXX");
	CHECK(mkdtemp(dir) != NULL);
	snprintf(o, sizeof(o), "con=%s/con", dir);
	plain = g_new(o, 1);
	snprintf(o, sizeof(o), "agent=%s/agent,log=%s/log,third=%s/third,multiport",
		 dir, dir, dir);
	multi = g_new(o, 3);

	for (size_t i = 0; i < nitems(tests); i++) {
		bool wanted = argc < 2;
		double t = now_s();

		for (int k = 1; k < argc; k++)
			wanted |= strcmp(argv[k], tests[i].name) == 0;
		if (!wanted)
			continue;
		printf("%s\n", tests[i].name);
		alarm((unsigned)(60 * scale));
		tests[i].run();
		alarm(0);
		printf("  ok, %.1f s\n", now_s() - t);
	}
	snprintf(o, sizeof(o), "rm -rf %s", dir);
	(void)!system(o);
	printf("console: all passed\n");
	return (0);
}
