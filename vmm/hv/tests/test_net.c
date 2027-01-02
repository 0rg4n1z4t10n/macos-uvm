/*
 * The virtio network cards: frames arrive whole in both directions, a driver
 * may start over at any time, and one that asks for nonsense only loses
 * frames.
 */
#include "net_host.h"
#include <pthread.h>
#include <string.h>
#include <unistd.h>

#define BUFS 64
#define BUF_SIZE 2048

static struct vm_dev *dev;
static struct gvq rx, tx;
static uint64_t rx_mem, tx_mem;
static uint32_t hdr_len;

struct buf { uint64_t gpa; };
static struct buf rx_buf[BUFS], tx_buf[BUFS];
static int tx_free;

static void
driver_start(enum irq_mode mode, uint32_t features)
{
	vio_write(dev, VTCFG_R_STATUS, 1, 0);
	vm_irq_mode(dev, mode);
	vio_write(dev, VTCFG_R_STATUS, 1, 3);
	features &= vio_read(dev, VTCFG_R_HOSTCAP, 4);
	vio_write(dev, VTCFG_R_GUESTCAP, 4, features);
	hdr_len = features & (1u << 15) ? 12 : 10;
	gvq_setup(&rx, dev, 0);
	gvq_setup(&tx, dev, 1);
	memset(rx.token, 0, rx.size * sizeof(void *));
	memset(tx.token, 0, tx.size * sizeof(void *));
	vio_write(dev, VTCFG_R_STATUS, 1, 7);
	tx_free = BUFS;
}

static void
rx_post(struct buf *b)
{
	struct gseg s[2] = { { b->gpa, hdr_len, true }, { b->gpa + 64, BUF_SIZE - 64, true } };

	CHECK(gvq_add(&rx, s, 2, b));
}

static void
rx_fill(void)
{
	for (int i = 0; i < BUFS; i++) {
		rx_buf[i].gpa = rx_mem + (uint64_t)i * BUF_SIZE;
		rx_post(&rx_buf[i]);
	}
}

/* The next frame the driver gets, or -1 after a second. */
static int
rx_get(uint8_t *frame)
{
	double end = now_s() + 1;
	struct buf *b;
	uint32_t len;

	while ((b = gvq_get(&rx, &len)) == NULL) {
		if (now_s() > end)
			return (-1);
		usleep(20);
	}
	CHECK(len >= hdr_len && len <= BUF_SIZE);
	memcpy(frame, vm_ram + b->gpa + 64, len - hdr_len);
	rx_post(b);
	return ((int)(len - hdr_len));
}

static bool
tx_put(const uint8_t *frame, uint32_t len)
{
	uint32_t got;
	struct buf *b;

	while ((b = gvq_get(&tx, &got)) != NULL)
		tx_free++;
	if (tx_free == 0)
		return (false);
	b = &tx_buf[tx.free_head % BUFS];
	b->gpa = tx_mem + (uint64_t)(tx.free_head % BUFS) * BUF_SIZE;
	memset(vm_ram + b->gpa, 0, 64);
	memcpy(vm_ram + b->gpa + 64, frame, len);
	struct gseg s[2] = { { b->gpa, hdr_len, false }, { b->gpa + 64, len, false } };
	if (!gvq_add(&tx, s, 2, b))
		return (false);
	tx_free--;
	gvq_kick(&tx);
	return (true);
}

static ssize_t
host_get(uint8_t *frame)
{
	double end = now_s() + 1;
	ssize_t n;

	while ((n = net_recv(frame, BUF_SIZE)) < 0 && now_s() < end)
		usleep(20);
	return (n);
}

static void
works(void)
{
	uint8_t a[BUF_SIZE], b[BUF_SIZE];

	for (int i = 0; i < 20; i++) {
		uint32_t len = 60 + (uint32_t)rand() % 1455, seed = (uint32_t)rand();

		pattern(seed, 0, a, len);
		net_send(a, len);
		CHECK(rx_get(b) == (int)len && memcmp(a, b, len) == 0);
		CHECK(tx_put(a, len));
		CHECK(host_get(b) == (ssize_t)len && memcmp(a, b, len) == 0);
	}
}

static void
start(enum irq_mode mode)
{
	uint8_t junk[BUF_SIZE];

	driver_start(mode, 0);
	CHECK(net_taken());
	usleep(1000);
	while (net_recv(junk, sizeof(junk)) > 0)
		;
	rx_fill();
	gvq_kick(&rx);
	works();
}

/* As the driver of macOS 11 to 15.0 does. */
static void
test_receive_buffers_without_notify(void)
{
	driver_start(IRQ_MSI, 0);
	rx_fill();
	works();
}

static void
test_frames(void)
{
	start(IRQ_MSI);
	start(IRQ_INTX);
	start(IRQ_MSIX);
}

#ifdef NET_VMNET
static void
test_host_refuses(void)
{
	uint8_t f[BUF_SIZE] = { 0 };
	struct buf *b = &rx_buf[0];

	start(IRQ_MSI);
	__atomic_store_n(&net_write_fails, 1, __ATOMIC_SEQ_CST);
	CHECK(tx_put(f, 1000));
	usleep(2000);
	__atomic_store_n(&net_write_fails, 0, __ATOMIC_SEQ_CST);
	works();
	__atomic_store_n(&net_read_fails, 1, __ATOMIC_SEQ_CST);
	net_send(f, 1000);
	usleep(2000);
	__atomic_store_n(&net_read_fails, 0, __ATOMIC_SEQ_CST);
	CHECK(rx_get(f) == 1000);
	works();

	/* A buffer that is too small for vmnet stays the guest's next one. */
	driver_start(IRQ_MSI, 0);
	uint16_t d = rx.free_head;
	b->gpa = rx_mem;
	rx_post(b);
	rx.desc[rx.desc[d].vd_next].vd_len = 1500;
	gvq_kick(&rx);
	for (int i = 0; i < 3; i++)
		net_send(f, 100);
	CHECK(net_taken());
	usleep(2000);
	CHECK(!gvq_pending(&rx));
	rx.desc[rx.desc[d].vd_next].vd_len = BUF_SIZE - 64;
	net_send(f, 200);
	CHECK(rx_get(f) == 200);
}
#endif

#ifdef NET_VMNET
/* Many connections at once: more frames than the guest has buffers for, and it is slow to give them back. */
static void
test_burst(void)
{
	enum { FRAMES = 200, LEN = 300 };
	uint8_t f[BUF_SIZE];
	unsigned long kicks = 0;
	int lost = 0, stuck = 0;

	start(IRQ_MSI);
	net_once = 1;
	for (int round = 0; round < 20; round++) {
		int got = 0, last = -1;

		kicks -= STAT(dev->notifies);
		for (int i = 0; i < FRAMES; i++) {
			pattern((uint32_t)i, 0, f, LEN);
			f[0] = (uint8_t)i;
			net_send(f, LEN);
		}
		usleep(3000);
		/* rx_get() gives each buffer back, but tells the device only if it asked to be told. */
		for (int n; last != FRAMES - 1 && (n = rx_get(f)) >= 0; got++) {
			CHECK(n == LEN && f[0] > last);
			last = f[0];
			gvq_kick(&rx);
		}
		stuck += last != FRAMES - 1;
		lost += FRAMES - got;
		kicks += STAT(dev->notifies);
	}
	net_once = 0;
	printf("  %d frames, %d lost, %d bursts stuck, %lu notifications\n", 20 * FRAMES, lost, stuck, kicks);
	CHECK(stuck == 0);
	works();
}
#endif

static void
test_frame_too_long(void)
{
	uint8_t f[BUF_SIZE] = { 0 };

	start(IRQ_MSI);
	CHECK(tx_put(f, BUF_SIZE - 64));
	usleep(2000);
	while (net_recv(f, sizeof(f)) > 0)
		;
	works();
}

/* A driver that starts over while frames move in both directions. */
static int sending;

static void *
sender(void *arg)
{
	uint8_t f[200] = { 0 };

	(void)arg;
	while (__atomic_load_n(&sending, __ATOMIC_SEQ_CST)) {
		net_send(f, sizeof(f));
		while (net_recv(f, sizeof(f)) > 0)
			;
	}
	return (NULL);
}

static void
test_reset_under_load(void)
{
	static const enum irq_mode modes[] = { IRQ_MSI, IRQ_INTX, IRQ_MSIX };
	uint8_t f[200] = { 0 };
	pthread_t t;

	__atomic_store_n(&sending, 1, __ATOMIC_SEQ_CST);
	pthread_create(&t, NULL, sender, NULL);
	for (int i = 0; i < 100; i++) {
		driver_start(modes[i % 3], 0);
		rx_fill();
		gvq_kick(&rx);
		for (int k = 0; k < rand() % 200; k++)
			(void)tx_put(f, sizeof(f));
		vio_write(dev, VTCFG_R_STATUS, 1, 0);
		memset(vm_ram + rx.gpa, 0xa5, rx.bytes);
		memset(vm_ram + tx.gpa, 0xa5, tx.bytes);
		usleep(200);
		for (size_t k = 0; k < rx.bytes; k++)
			CHECK(vm_ram[rx.gpa + k] == 0xa5 && vm_ram[tx.gpa + k] == 0xa5);
	}
	__atomic_store_n(&sending, 0, __ATOMIC_SEQ_CST);
	pthread_join(t, NULL);
	start(IRQ_MSI);
}

static void
test_nonsense(void)
{
	uint8_t f[BUF_SIZE] = { 0 };
	struct gseg s[3] = { { rx_mem, 4, true }, { rx_mem + 64, 1984, true } };

	/* The header's descriptor too short, and nothing after the header. */
	for (int i = 0; i < 2; i++) {
		driver_start(IRQ_MSI, 0);
		s[0].len = i == 0 ? 4 : hdr_len;
		CHECK(gvq_add(&rx, s, 2 - i, f));
		gvq_kick(&rx);
		net_send(f, 100);
		usleep(2000);
		start(IRQ_MSI);
	}
	/* 4 GB and 100 bytes. */
	for (int i = 0; i < 3; i++) {
		s[i] = (struct gseg){ 0, RAM_SIZE - 4096, false };
	}
	CHECK(gvq_add(&tx, s, 3, f));
	tx.desc[tx.desc[tx.desc[0].vd_next].vd_next].vd_next = 0;
	gvq_kick(&tx);
	usleep(2000);
	/* The driver changes its mind about the features, and the address. */
	start(IRQ_MSI);
	for (int i = 0; i < 20; i++)
		vio_write(dev, VTCFG_R_GUESTCAP, 4, 0);
	works();
	vio_write(dev, VTCFG_R_CFG0 + 4, 4, 0);
	works();
}

/* A driver with no buffers left that wants to hear of it (NOTIFY_ON_EMPTY) is told, and the device then waits for them. */
static void
test_waits_when_empty(void)
{
	uint8_t f[100] = { 0 };
	double before, used;
	struct timespec t;

	driver_start(IRQ_MSI, 1u << 24);
#ifdef NET_VMNET
	net_once = 1;	/* as vmnet, which calls back for new frames only; else the stand-in itself spins */
#endif
	net_send(f, sizeof(f));
	usleep(20000);
	CHECK(clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &t) == 0);
	before = (double)t.tv_sec + (double)t.tv_nsec / 1e9;
	usleep(200000);
	CHECK(clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &t) == 0);
	used = (double)t.tv_sec + (double)t.tv_nsec / 1e9 - before;
	/* A thread that spins uses all of the 200 ms; the test's own stand-ins for vmnet poll, and use some. */
	CHECK(used < 0.1);
	/* The frame is still there for the buffers that come. */
	rx_fill();
	gvq_kick(&rx);
	CHECK(rx_get(f) == (int)sizeof(f));
#ifdef NET_VMNET
	net_once = 0;
#endif
	start(IRQ_MSI);
}

int
main(void)
{
	setvbuf(stdout, NULL, _IOLBF, 0);
	alarm(60);
	dev = net_add_device();
	CHECK(dev != NULL);
	rx_mem = vm_alloc(BUFS * BUF_SIZE);
	tx_mem = vm_alloc(BUFS * BUF_SIZE);
	/* Before there are queues. */
	vio_write(dev, VTCFG_R_QNOTIFY, 2, 0);
	vio_write(dev, VTCFG_R_QNOTIFY, 2, 1);
	RUN(test_frames());
	RUN(test_receive_buffers_without_notify());
	RUN(test_waits_when_empty());
#ifdef NET_VMNET
	RUN(test_host_refuses());
	RUN(test_burst());
#endif
	RUN(test_frame_too_long());
	RUN(test_nonsense());
	RUN(test_reset_under_load());
	_exit(0);
}
