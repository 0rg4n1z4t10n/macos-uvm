/*
 * pci_virtio_block.c and block_if.c on a raw image.
 */
#include "testvm.h"
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <string.h>
#include <sys/file.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <xhyve/block_if.h>

#define SECTORS 8192u
#define SIZE (SECTORS * 512u)

enum { READ = 0, WRITE = 1, FLUSH = 4, IDENT = 8, DISCARD = 11 };
enum { S_OK = 0, S_IOERR = 1, S_UNSUPP = 2, S_NONE = 0xff };

extern const void *test_pci_de_vblk;
static char image[] = "/tmp/test-block-XXXXXX";
static int image_fd;
static struct vm_dev *dev;
static struct gvq vq;
static int scale = 1;

struct req {
	uint64_t gpa;		/* header, then the status byte, then the data */
	uint32_t len;
};

#define STATUS(r) (vm_ram[(r)->gpa + 16])
#define DATA(r) (vm_ram + (r)->gpa + 4096)

static void
driver_start(enum irq_mode mode)
{
	vio_write(dev, VTCFG_R_STATUS, 1, 0);
	vm_irq_mode(dev, mode);
	vio_write(dev, VTCFG_R_STATUS, 1, 3);
	vio_write(dev, VTCFG_R_GUESTCAP, 4, vio_read(dev, VTCFG_R_HOSTCAP, 4) & ~(uint32_t)VIRTIO_RING_F_EVENT_IDX);
	gvq_setup(&vq, dev, 0);
	vio_write(dev, VTCFG_R_STATUS, 1, 7);
}

/* macOS 14.0's driver reads the device's registers from 24, as with MSI-X, without having that on. */
static void
test_registers(void)
{
	static const int at[] = { VTCFG_R_CFG1, VTCFG_R_CFG0, VTCFG_R_CFG1 };
	uint8_t c[60];
	uint32_t sectors, block;

	for (int i = 0; i < 3; i++) {
		vio_write(dev, VTCFG_R_STATUS, 1, 0);
		vm_irq_mode(dev, IRQ_MSI);
		for (int n = 0; n < 60; n++)
			c[n] = (uint8_t)vio_read(dev, at[i] + n, 1);
		memcpy(&sectors, c, 4);
		memcpy(&block, c + 20, 4);
		CHECK(sectors == SECTORS && block == 512);
	}
	vio_write(dev, VTCFG_R_STATUS, 1, 0);
	CHECK(vio_read(dev, VTCFG_R_CFG1 + 20, 4) == 512);
	vio_write(dev, VTCFG_R_STATUS, 1, 0);
	CHECK(vio_read(dev, VTCFG_R_CFG0, 4) == SECTORS && vio_read(dev, VTCFG_R_CFG1, 4) == 0);
	vio_write(dev, VTCFG_R_STATUS, 1, 0);
	CHECK(vio_read(dev, VTCFG_R_CFG0 + 20, 4) == 512);
	vio_write(dev, VTCFG_R_STATUS, 1, 0);
	vio_write(dev, VTCFG_R_QVEC, 2, 0);
	CHECK(vio_read(dev, VTCFG_R_QVEC, 2) == 0 && vio_read(dev, VTCFG_R_CFG1 + 20, 4) == 512);
	vio_write(dev, VTCFG_R_STATUS, 1, 0);
	CHECK(vio_read(dev, VTCFG_R_CFG0, 4) == SECTORS);
}

static struct req *
new_req(uint32_t max)
{
	struct req *r = calloc(1, sizeof(*r));

	r->gpa = vm_alloc(4096 + max);
	return (r);
}

static bool
submit(struct req *r, uint32_t type, uint64_t sector, uint32_t len, int parts)
{
	struct { uint32_t type, prio; uint64_t sector; } h = { type, 0, sector };
	struct gseg seg[34];
	int n = 0;

	memcpy(vm_ram + r->gpa, &h, 16);
	STATUS(r) = S_NONE;
	seg[n++] = (struct gseg){ r->gpa, 16, false };
	for (int i = 0; i < parts && len > 0; i++) {
		uint32_t a = len / (uint32_t)parts * (uint32_t)i;
		uint32_t b = i + 1 == parts ? len : len / (uint32_t)parts * (uint32_t)(i + 1);

		seg[n++] = (struct gseg){ r->gpa + 4096 + a, b - a, type != WRITE && type != DISCARD };
	}
	seg[n++] = (struct gseg){ r->gpa + 16, 1, true };
	r->len = len;
	return (gvq_add(&vq, seg, n, r));
}

static struct req *
complete(void)
{
	uint32_t len;
	struct req *r;
	double end = now_s() + 10;

	while ((r = gvq_get(&vq, &len)) == NULL)
		CHECK(vm_irq_wait(dev) && now_s() < end);
	return (r);
}

static int
request(struct req *r, uint32_t type, uint64_t sector, uint32_t len, int parts)
{
	CHECK(submit(r, type, sector, len, parts));
	gvq_kick(&vq);
	CHECK(complete() == r);
	return (STATUS(r));
}

static void
test_data(enum irq_mode mode)
{
	struct req *r = new_req(256 << 10);
	uint8_t *file = malloc(256 << 10);

	driver_start(mode);
	for (int i = 0; i < 400 / scale; i++) {
		uint32_t len = 512u * (1 + (uint32_t)rand() % 500), seed = (uint32_t)rand();
		uint32_t sector = (uint32_t)rand() % (SECTORS - len / 512 + 1);
		int parts = 1 + rand() % 32;

		pattern(seed, 0, DATA(r), len);
		CHECK(request(r, WRITE, sector, len, parts) == S_OK);
		CHECK(pread(image_fd, file, len, sector * 512) == (ssize_t)len);
		CHECK(pattern_ok(seed, 0, file, len));
		memset(DATA(r), 0, len);
		CHECK(request(r, READ, sector, len, parts) == S_OK);
		CHECK(pattern_ok(seed, 0, DATA(r), len));
	}
	CHECK(request(r, FLUSH, 0, 0, 0) == S_OK);
	free(file);
	free(r);
}

static void
test_small_requests(enum irq_mode mode)
{
	struct req *r = new_req(4096);

	driver_start(mode);
	memset(DATA(r), 0xee, 64);
	CHECK(request(r, IDENT, 0, 20, 1) == S_OK);
	CHECK(memcmp(DATA(r), "BHYVE-", 6) == 0 && DATA(r)[20] == 0xee);
	CHECK(request(r, 77, 0, 512, 1) == S_UNSUPP);
	free(r);
}

static void
test_out_of_range(void)
{
	struct { uint64_t sector; uint32_t num, flags; } d;
	struct req *r = new_req(64 << 10);
	struct stat st;
	static const uint64_t far[] = { SECTORS, SECTORS + 1, 1ull << 40,
		1ull << 54, 1ull << 55, (1ull << 55) + 1, ~0ull };

	driver_start(IRQ_MSI);
	pattern(1, 0, DATA(r), 4096);
	CHECK(request(r, WRITE, 0, 4096, 1) == S_OK);
	for (size_t i = 0; i < sizeof(far) / sizeof(far[0]); i++) {
		CHECK(request(r, READ, far[i], 512, 1) == S_IOERR);
		memset(DATA(r), 0x11, 512);
		CHECK(request(r, WRITE, far[i], 512, 1) == S_IOERR);
	}
	CHECK(request(r, READ, SECTORS - 1, 1024, 1) == S_IOERR);
	CHECK(request(r, WRITE, SECTORS - 1, 1024, 2) == S_IOERR);
	CHECK(request(r, READ, SECTORS - 1, 512, 1) == S_OK);
	CHECK(request(r, READ, 0, 4096, 1) == S_OK);
	CHECK(pattern_ok(1, 0, DATA(r), 4096));

	if (vio_read(dev, VTCFG_R_HOSTCAP, 4) & (1u << 13)) {
		d.sector = 1; d.num = 1; d.flags = 0;
		memcpy(DATA(r), &d, 16);
		CHECK(request(r, DISCARD, 0, 16, 1) == S_OK);
		/* 4 GB and a sector: not the one sector it would wrap to. */
		d.sector = 2; d.num = (1u << 23) + 1;
		memcpy(DATA(r), &d, 16);
		CHECK(request(r, DISCARD, 0, 16, 1) == S_IOERR);
		d.sector = ~0ull; d.num = 1;
		memcpy(DATA(r), &d, 16);
		CHECK(request(r, DISCARD, 0, 16, 1) == S_IOERR);
		CHECK(request(r, READ, 0, 4096, 1) == S_OK);
		for (int i = 0; i < 512; i++)
			CHECK(DATA(r)[512 + i] == 0);
		CHECK(pattern_ok(1, 1024, DATA(r) + 1024, 3072));
	}
	CHECK(fstat(image_fd, &st) == 0 && st.st_size == SIZE);
	free(r);
}

/* The host's disk fills up in the middle of a write. */
static void
test_short_write(void)
{
	struct req *r = new_req(64 << 10);
	struct rlimit old, half;

	driver_start(IRQ_MSI);
	signal(SIGXFSZ, SIG_IGN);
	CHECK(getrlimit(RLIMIT_FSIZE, &old) == 0);
	half = (struct rlimit){ .rlim_cur = SIZE / 2, .rlim_max = old.rlim_max };
	CHECK(setrlimit(RLIMIT_FSIZE, &half) == 0);
	CHECK(request(r, WRITE, SECTORS / 2 - 8, 8192, 2) == S_IOERR);
	CHECK(setrlimit(RLIMIT_FSIZE, &old) == 0);
	CHECK(request(r, WRITE, SECTORS / 2 - 8, 8192, 2) == S_OK);
	free(r);
}

/* As many as the queue holds, in any order, over and over. */
static void
test_depth(enum irq_mode mode)
{
	enum { N = 42, LEN = 8192 };
	struct req *r[N];
	uint32_t seed[N], sector[N];
	int left;

	driver_start(mode);
	for (int i = 0; i < N; i++) {
		r[i] = new_req(LEN);
		sector[i] = (uint32_t)i * (LEN / 512);
	}
	for (int round = 0; round < 60 / scale; round++) {
		for (int w = 1; w >= 0; w--) {
			for (int i = 0; i < N; i++) {
				if (w) {
					seed[i] = (uint32_t)rand();
					pattern(seed[i], 0, DATA(r[i]), LEN);
				} else
					memset(DATA(r[i]), 0, LEN);
				CHECK(submit(r[i], (uint32_t)w, sector[i], LEN, 1));
				if (i % 5 == 0)
					gvq_kick(&vq);
			}
			gvq_kick(&vq);
			for (left = N; left > 0; left--)
				CHECK(STATUS(complete()) == S_OK);
		}
		for (int i = 0; i < N; i++)
			CHECK(pattern_ok(seed[i], 0, DATA(r[i]), LEN));
	}
	for (int i = 0; i < N; i++)
		free(r[i]);
}

/* A guest that names the same descriptor more than once. */
static void
test_same_request_twice(void)
{
	struct req *r = new_req(256 << 10);

	for (int round = 0; round < 20; round++) {
		driver_start(IRQ_MSI);
		CHECK(submit(r, READ, 0, 256 << 10, 1));
		for (int i = 1; i < vq.size; i++)
			vq.avail->va_ring[i] = vq.avail->va_ring[0];
		__atomic_store_n(&vq.avail->va_idx, vq.size, __ATOMIC_RELEASE);
		gvq_kick(&vq);
		__atomic_store_n(&vq.avail->va_idx, (uint16_t)(vq.size + 100), __ATOMIC_RELEASE);
		gvq_kick(&vq);
	}
	driver_start(IRQ_MSI);
	CHECK(request(r, READ, 0, 512, 1) == S_OK);
	free(r);
}

/* After a reset the device touches neither the rings nor the buffers. */
static void
test_reset(void)
{
	enum { N = 20, LEN = 128 << 10 };
	struct req *r[N];

	for (int i = 0; i < N; i++)
		r[i] = new_req(LEN);
	for (int round = 0; round < 100 / scale; round++) {
		driver_start(IRQ_MSI);
		for (int i = 0; i < N; i++)
			CHECK(submit(r[i], READ, 0, LEN, 1));
		gvq_kick(&vq);
		if (round & 1)
			usleep((useconds_t)(rand() % 300));
		vio_write(dev, VTCFG_R_STATUS, 1, 0);
		for (int i = 0; i < N; i++)
			memset(vm_ram + r[i]->gpa, 0xa5, 4096 + LEN);
		memset(vm_ram + vq.gpa, 0xa5, vq.bytes);
		usleep(300);
		for (int i = 0; i < N; i++)
			for (int j = 0; j < 4096 + LEN; j++)
				CHECK(vm_ram[r[i]->gpa + (uint64_t)j] == 0xa5);
		for (size_t j = 0; j < vq.bytes; j++)
			CHECK(vm_ram[vq.gpa + j] == 0xa5);
	}
	for (int i = 0; i < N; i++)
		free(r[i]);
}

/* block_if.c by itself: cancelling from another thread, and closing. */

struct breq {
	struct blockif_req r;
	pthread_mutex_t mtx;
	pthread_cond_t cond;
	int done, err;
	bool cancelled;
};

static void
breq_done(struct blockif_req *br, int err)
{
	struct breq *b = br->br_param;

	pthread_mutex_lock(&b->mtx);
	b->err = err;
	b->done++;
	pthread_cond_signal(&b->cond);
	pthread_mutex_unlock(&b->mtx);
}

static void
test_blockif(void)
{
	enum { N = 64, LEN = 64 << 10 };
	static uint8_t buf[N][LEN];
	struct breq *b = calloc(N, sizeof(*b));
	struct blockif_ctxt *bc;
	int cancelled = 0, ran = 0;

	flock(image_fd, LOCK_UN);
	for (int round = 0; round < 60 / scale; round++) {
		bc = blockif_open(image, "t", 1);
		CHECK(bc != NULL && blockif_size(bc) == SIZE && blockif_is_ro(bc));
		for (int i = 0; i < N; i++) {
			memset(&b[i], 0, sizeof(b[i]));
			pthread_mutex_init(&b[i].mtx, NULL);
			pthread_cond_init(&b[i].cond, NULL);
			b[i].r.br_iov[0].iov_base = buf[i];
			b[i].r.br_iov[0].iov_len = LEN;
			b[i].r.br_iovcnt = 1;
			b[i].r.br_resid = LEN;
			/* Neighbours, so that some wait for others. */
			b[i].r.br_offset = i % 8 * LEN;
			b[i].r.br_callback = breq_done;
			b[i].r.br_param = &b[i];
			CHECK(blockif_read(bc, &b[i].r) == 0);
		}
		for (int i = rand() % 4; i < N; i += 1 + rand() % 3) {
			int e = blockif_cancel(bc, &b[i].r);

			CHECK(e == 0 || e == EBUSY || e == EINVAL);
			if (e == 0) {
				b[i].cancelled = true;
				cancelled++;
			}
		}
		for (int i = 0; i < N; i++) {
			if (b[i].cancelled)
				continue;
			pthread_mutex_lock(&b[i].mtx);
			while (b[i].done == 0)
				pthread_cond_wait(&b[i].cond, &b[i].mtx);
			pthread_mutex_unlock(&b[i].mtx);
			CHECK(b[i].done == 1 && b[i].err == 0 && b[i].r.br_resid == 0);
			ran++;
		}
		CHECK(blockif_close(bc) == 0);
		for (int i = 0; i < N; i++)
			CHECK(b[i].done == (b[i].cancelled ? 0 : 1));
	}
	CHECK(cancelled > 0 && ran > 0);
	free(b);
}

/* What a pause waits for before the host copies the disk files: every queued write written. */
static void
test_quiesce(void)
{
	enum { N = 32, LEN = 64 << 10 };
	static uint8_t buf[N][LEN];
	struct breq *b = calloc(N, sizeof(*b));
	char name[] = "/tmp/test-block-XXXXXX";
	int fd = mkstemp(name);
	struct blockif_ctxt *bc;
	struct timespec t0, t1;

	CHECK(fd >= 0 && ftruncate(fd, SIZE) == 0);
	bc = blockif_open(name, "q", 0);
	CHECK(bc != NULL);
	CHECK(blockif_quiesce_all(1000) == 0);
	for (int i = 0; i < N; i++) {
		memset(buf[i], 'a' + i % 26, LEN);
		pthread_mutex_init(&b[i].mtx, NULL);
		pthread_cond_init(&b[i].cond, NULL);
		b[i].r.br_iov[0].iov_base = buf[i];
		b[i].r.br_iov[0].iov_len = LEN;
		b[i].r.br_iovcnt = 1;
		b[i].r.br_resid = LEN;
		b[i].r.br_offset = (off_t)(i % 16) * LEN;
		b[i].r.br_callback = breq_done;
		b[i].r.br_param = &b[i];
		CHECK(blockif_write(bc, &b[i].r) == 0);
	}
	clock_gettime(CLOCK_MONOTONIC, &t0);
	CHECK(blockif_quiesce_all(5000) == 0);
	clock_gettime(CLOCK_MONOTONIC, &t1);
	CHECK(t1.tv_sec - t0.tv_sec < 2);
	for (int i = 0; i < N; i++)
		CHECK(b[i].done == 1 && b[i].err == 0);
	for (int i = 16; i < N; i++) {
		uint8_t got[LEN];

		CHECK(pread(fd, got, LEN, (off_t)(i % 16) * LEN) == LEN && memcmp(got, buf[i], LEN) == 0);
	}
	CHECK(blockif_close(bc) == 0);
	CHECK(blockif_quiesce_all(1000) == 0);
	unlink(name);
	close(fd);
	free(b);
}

static struct vm_dev *
new_disk(const char *more)
{
	char name[] = "/tmp/test-block-XXXXXX", opts[64];
	int fd = mkstemp(name);
	struct vm_dev *d;

	CHECK(fd >= 0 && ftruncate(fd, SIZE) == 0);
	snprintf(opts, sizeof(opts), "%s%s", name, more);
	d = vm_add_device(test_pci_de_vblk, opts);
	unlink(name);
	close(fd);
	CHECK(d != NULL);
	return (d);
}

static void
test_read_only(void)
{
	struct vm_dev *rw = new_disk(""), *ro = new_disk(",ro");

	CHECK(vio_read(ro, VTCFG_R_HOSTCAP, 4) & (1u << 5));
	CHECK(!(vio_read(rw, VTCFG_R_HOSTCAP, 4) & (1u << 5)));
}

int
main(void)
{
	setvbuf(stdout, NULL, _IOLBF, 0);
	if (getenv("TEST_SCALE") != NULL)
		scale = atoi(getenv("TEST_SCALE"));
	alarm(120);
	image_fd = mkstemp(image);
	CHECK(image_fd >= 0 && ftruncate(image_fd, SIZE) == 0);
	RUN(test_blockif());
	dev = vm_add_device(test_pci_de_vblk, image);
	CHECK(dev != NULL && vio_read(dev, VTCFG_R_CFG0, 4) == SECTORS);
	RUN(test_registers());
	RUN(test_small_requests(IRQ_MSI));
	RUN(test_small_requests(IRQ_INTX));
	RUN(test_small_requests(IRQ_MSIX));
	RUN(test_data(IRQ_MSI));
	RUN(test_data(IRQ_INTX));
	RUN(test_data(IRQ_MSIX));
	RUN(test_depth(IRQ_MSI));
	RUN(test_depth(IRQ_INTX));
	RUN(test_out_of_range());
	RUN(test_short_write());
	RUN(test_same_request_twice());
	RUN(test_reset());
	/* The small reads without the thread. */
	unlink(image);
	strcpy(image, "/tmp/test-block-XXXXXX");
	image_fd = mkstemp(image);
	CHECK(image_fd >= 0 && ftruncate(image_fd, SIZE) == 0);
	setenv("UVM_VMM_READ_NOW", "128", 1);
	dev = vm_add_device(test_pci_de_vblk, image);
	CHECK(dev != NULL);
	RUN(test_data(IRQ_MSI));
	RUN(test_data(IRQ_INTX));
	RUN(test_depth(IRQ_MSI));
	RUN(test_out_of_range());
	RUN(test_reset());
	RUN(test_read_only());
	RUN(test_quiesce());
	unlink(image);
	return (0);
}
