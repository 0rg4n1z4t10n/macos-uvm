/*
 * Nine disks at once, virtio-blk and AHCI, and what is left on their images
 * when the driver starts over, the VMM ends or is killed in the middle of
 * writes. Every sector says which disk, sector and write it belongs to.
 */
#include "ahci.h"
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

#define DISKS 9
#define VIRTIO_DISKS 5
#define SECTORS 16384u
#define DEPTH 32
#define MAX_COUNT 256u
#define DMA (MAX_COUNT * 512u)

enum { READ_NCQ = 0x60, WRITE_NCQ = 0x61, AHCI_FLUSH = 0xea };
enum op { READ, WRITE, FLUSH, LOOK };

extern const void *test_pci_de_vblk, *test_pci_de_ahci_hd;
static int scale = 1;

/* Shared with the parent of a process that gets killed. */
struct ledger {
	uint32_t issued[SECTORS];	/* the last write that was started */
	uint32_t safe[SECTORS];		/* the last one before a flush that completed */
	uint32_t writes, flushes, restarts;
};
static struct ledger *ledgers;

struct job {
	enum op op;
	uint32_t sector, count, gen;
	uint32_t done_before;		/* a flush covers the writes completed before it */
	bool busy;
};

struct disk {
	int nr;
	char image[40];
	struct ledger *l;
	struct vm_dev *dev;
	struct ahci_drv ahci;
	struct gvq vq;
	uint64_t head[DEPTH], dma;
	struct job job[DEPTH];
	uint32_t gen, nr_done;
	uint32_t have[SECTORS];		/* the write each sector holds */
	uint32_t done_at[SECTORS];	/* and as the how manieth it completed */
	uint32_t rnd;
	uint64_t requests;
	pthread_t thread;
};
static struct disk disks[DISKS];

static uint32_t
rnd(struct disk *d, uint32_t n)
{
	d->rnd ^= d->rnd << 13;
	d->rnd ^= d->rnd >> 17;
	d->rnd ^= d->rnd << 5;
	return (d->rnd % n);
}

struct label { uint32_t magic, disk, sector, gen; };

static void
fill(int disk, uint32_t sector, uint32_t gen, uint8_t *buf)
{
	struct label l = { 0x4b534944, (uint32_t)disk, sector, gen };

	memcpy(buf, &l, sizeof(l));
	for (uint32_t i = sizeof(l) / 4; i < 512 / 4; i++) {
		uint32_t v = (gen * 0x9e3779b1u + sector * 128 + i) * 0x85ebca77u ^ (uint32_t)disk;

		memcpy(buf + i * 4, &v, 4);
	}
}

/* Which write a sector's contents are from. */
static uint32_t
gen_of(int disk, uint32_t sector, const uint8_t *buf)
{
	uint8_t want[512];
	struct label l;

	memcpy(&l, buf, sizeof(l));
	fill(disk, sector, l.gen, want);
	if (memcmp(buf, want, 512) != 0) {
		fprintf(stderr, "disk %d sector %u: magic %#x, disk %u, sector %u, write %u\n",
		    disk, sector, l.magic, l.disk, l.sector, l.gen);
		CHECK(!"a sector holds something that was never written there");
	}
	return (l.gen);
}

static uint8_t *data(struct disk *d, int s) { return (vm_ram + d->dma + (uint32_t)s * DMA); }
static bool is_ahci(const struct disk *d) { return (d->nr >= VIRTIO_DISKS); }

static void
driver_start(struct disk *d)
{
	struct ahci_drv *a = &d->ahci;
	uint32_t cmd = AHCI_P_CMD_SUD | AHCI_P_CMD_POD | AHCI_P_CMD_FRE;

	if (!is_ahci(d)) {
		vio_write(d->dev, VTCFG_R_STATUS, 1, 0);
		vm_irq_mode(d->dev, d->nr % 2 ? IRQ_MSI : IRQ_INTX);
		vio_write(d->dev, VTCFG_R_STATUS, 1, 3);
		vio_write(d->dev, VTCFG_R_GUESTCAP, 4, vio_read(d->dev, VTCFG_R_HOSTCAP, 4) & ~(uint32_t)VIRTIO_RING_F_EVENT_IDX);
		gvq_setup(&d->vq, d->dev, 0);
		memset(d->vq.token, 0, d->vq.size * sizeof(void *));
		vio_write(d->dev, VTCFG_R_STATUS, 1, 7);
		return;
	}
	vm_irq_mode(d->dev, IRQ_MSI);
	port_put(a, AHCI_P_CMD, cmd);
	for (double end = now_s() + 20; port_get(a, AHCI_P_CMD) & AHCI_P_CMD_CR;)
		CHECK(now_s() < end);
	CHECK(port_get(a, AHCI_P_CI) == 0 && port_get(a, AHCI_P_SACT) == 0);
	port_put(a, AHCI_P_CLB, (uint32_t)a->clb);
	port_put(a, AHCI_P_FB, (uint32_t)a->fb);
	port_put(a, AHCI_P_IS, ~0u);
	hba_put(a, AHCI_IS, ~0u);
	hba_put(a, AHCI_GHC, AHCI_GHC_AE | AHCI_GHC_IE);
	port_put(a, AHCI_P_IE, 0x7dc000ff);
	port_put(a, AHCI_P_CMD, cmd | AHCI_P_CMD_CLO);
	port_put(a, AHCI_P_CMD, cmd | AHCI_P_CMD_ST);
}

static void
add_disk(struct disk *d)
{
	d->dev = vm_add_device(is_ahci(d) ? test_pci_de_ahci_hd : test_pci_de_vblk, d->image);
	CHECK(d->dev != NULL);
	d->dev->pi.pi_slot = (uint8_t)d->nr;
	d->dma = vm_alloc(DEPTH * DMA);
	if (is_ahci(d)) {
		d->ahci.dev = d->dev;
		d->ahci.clb = vm_alloc(4096);
		d->ahci.fb = vm_alloc(4096);
		d->ahci.ct = vm_alloc(SLOTS * CT_SIZE);
	} else
		for (int s = 0; s < DEPTH; s++)
			d->head[s] = vm_alloc(32);
	driver_start(d);
}

/* Hands job S to the device, in pieces of odd numbers of sectors. */
static void
submit(struct disk *d, int s)
{
	struct job *j = &d->job[s];
	uint32_t len = j->count * 512, at = 0;
	uint64_t gpa = d->dma + (uint32_t)s * DMA;
	int most = is_ahci(d) ? 120 : 3, n = 0;

	j->busy = true;
	d->requests++;
	if (is_ahci(d)) {
		if (j->op == FLUSH)
			slot_cmd(&d->ahci, s, AHCI_FLUSH, 0, 0, 0);
		else {
			for (; at < len; n++) {
				uint32_t c = 512u * (1 + rnd(d, 8));

				c = n + 1 == most ? len - at : min(len - at, c);
				slot_prd(&d->ahci, s, n, gpa + at, c);
				at += c;
			}
			slot_cmd(&d->ahci, s, j->op == WRITE ? WRITE_NCQ : READ_NCQ, j->sector, j->count, n);
			port_put(&d->ahci, AHCI_P_SACT, 1u << s);
		}
		port_put(&d->ahci, AHCI_P_CI, 1u << s);
		return;
	}
	struct { uint32_t type, prio; uint64_t sector; } h = {
		j->op == FLUSH ? 4 : j->op == WRITE, 0, j->sector };
	struct gseg seg[2 + 3];
	memcpy(vm_ram + d->head[s], &h, 16);
	vm_ram[d->head[s] + 16] = 0xff;
	seg[n++] = (struct gseg){ d->head[s], 16, false };
	for (; at < len;) {
		uint32_t c = 512u * (1 + rnd(d, 150));

		c = n == most ? len - at : min(len - at, c);
		seg[n++] = (struct gseg){ gpa + at, c, j->op != WRITE };
		at += c;
	}
	seg[n++] = (struct gseg){ d->head[s] + 16, 1, true };
	CHECK(gvq_add(&d->vq, seg, n, (void *)(uintptr_t)(s + 1)));
	gvq_kick(&d->vq);
}

static void
finish(struct disk *d, int s)
{
	struct job *j = &d->job[s];

	CHECK(j->busy);
	j->busy = false;
	d->nr_done++;
	switch (j->op) {
	case READ:
		for (uint32_t i = 0; i < j->count; i++)
			CHECK(gen_of(d->nr, j->sector + i, data(d, s) + i * 512) == d->have[j->sector + i]);
		break;
	case WRITE:
		for (uint32_t i = 0; i < j->count; i++) {
			d->have[j->sector + i] = j->gen;
			d->done_at[j->sector + i] = d->nr_done;
		}
		break;
	case LOOK:
		break;
	case FLUSH:
		for (uint32_t i = 0; i < SECTORS; i++)
			if ((int32_t)(d->done_at[i] - j->done_before) <= 0)
				__atomic_store_n(&d->l->safe[i], d->have[i], __ATOMIC_RELEASE);
		STAT_ADD(d->l->flushes, 1);
		break;
	}
}

/* Waits for the device's interrupt, then takes what is ready. */
static void
complete(struct disk *d)
{
	int got = 0;

	while (got == 0) {
		uint32_t len;
		uintptr_t t;

		CHECK(vm_irq_wait(d->dev));
		if (!is_ahci(d)) {
			while ((t = (uintptr_t)gvq_get(&d->vq, &len)) != 0) {
				CHECK(vm_ram[d->head[t - 1] + 16] == 0);
				finish(d, (int)t - 1);
				got++;
			}
			continue;
		}
		hba_put(&d->ahci, AHCI_IS, ~0u);
		uint32_t is = port_get(&d->ahci, AHCI_P_IS);
		port_put(&d->ahci, AHCI_P_IS, is);
		CHECK((is & (AHCI_P_IX_TFE | AHCI_P_IX_HBF)) == 0);
		uint32_t active = port_get(&d->ahci, AHCI_P_SACT) | port_get(&d->ahci, AHCI_P_CI);
		__atomic_thread_fence(__ATOMIC_SEQ_CST);
		for (int s = 0; s < DEPTH; s++)
			if (d->job[s].busy && !(active & 1u << s)) {
				finish(d, s);
				got++;
			}
	}
}

static int
nr_busy(struct disk *d, enum op op)
{
	int n = 0;

	for (int s = 0; s < DEPTH; s++)
		n += d->job[s].busy && d->job[s].op == op;
	return (n);
}

static bool
overlaps(struct disk *d, const struct job *j)
{
	for (int s = 0; s < DEPTH; s++)
		if (d->job[s].busy && d->job[s].op != FLUSH && j->sector < d->job[s].sector + d->job[s].count &&
		    d->job[s].sector < j->sector + j->count)
			return (true);
	return (false);
}

/*
 * The driver gives up on everything under way and starts over, as after a
 * timeout. Writes that were under way may or may not have happened, sector by
 * sector; the rest must be as it was.
 */
static void
start_over(struct disk *d)
{
	struct job was[DEPTH];
	bool open[SECTORS] = { false };

	memcpy(was, d->job, sizeof(was));
	for (int s = 0; s < DEPTH; s++) {
		for (uint32_t i = 0; was[s].busy && was[s].op == WRITE && i < was[s].count; i++)
			open[was[s].sector + i] = true;
		d->job[s].busy = false;
	}
	driver_start(d);
	memset(vm_ram + d->dma, 0xee, DEPTH * DMA);
	STAT_ADD(d->l->restarts, 1);
	for (uint32_t at = 0; at < SECTORS; at += MAX_COUNT) {
		d->job[0] = (struct job){ .op = LOOK, .sector = at, .count = MAX_COUNT };
		submit(d, 0);
		while (d->job[0].busy)
			complete(d);
		for (uint32_t i = 0; i < MAX_COUNT; i++) {
			uint32_t gen = gen_of(d->nr, at + i, data(d, 0) + i * 512);

			if (open[at + i]) {
				CHECK(gen <= d->l->issued[at + i]);
				d->have[at + i] = gen;
				d->done_at[at + i] = d->nr_done;
			} else
				CHECK(gen == d->have[at + i]);
		}
	}
}

struct plan { uint32_t requests; uint32_t reads, flushes, restarts; };	/* the last three: one in so many, 0 is none */

static struct plan plan;

static void *
drive(void *arg)
{
	struct disk *d = arg;

	for (uint32_t n = 0; plan.requests == 0 || n < plan.requests; n++) {
		struct job j = { .op = WRITE };
		int s;

		if (plan.restarts != 0 && rnd(d, plan.restarts) == 0)
			start_over(d);
		if (plan.reads != 0 && rnd(d, plan.reads) == 0)
			j.op = READ;
		else if (plan.flushes != 0 && rnd(d, plan.flushes) == 0)
			j.op = FLUSH;
		if (j.op != FLUSH) {
			j.count = 1 + rnd(d, rnd(d, 3) == 0 ? MAX_COUNT : 16);
			/* The last eighth is never written. */
			j.sector = rnd(d, (j.op == READ ? SECTORS : SECTORS / 8 * 7) - j.count + 1);
		}
		/* A disk that isn't virtio takes no flush among queued commands. */
		while (overlaps(d, &j) || (is_ahci(d) && (nr_busy(d, FLUSH) > 0 ||
		    (j.op == FLUSH && nr_busy(d, READ) + nr_busy(d, WRITE) > 0))))
			complete(d);
		while (nr_busy(d, READ) + nr_busy(d, WRITE) + nr_busy(d, FLUSH) == DEPTH)
			complete(d);
		for (s = 0; d->job[s].busy; s++)
			;
		if (j.op == WRITE) {
			j.gen = ++d->gen;
			for (uint32_t i = 0; i < j.count; i++) {
				fill(d->nr, j.sector + i, j.gen, data(d, s) + i * 512);
				__atomic_store_n(&d->l->issued[j.sector + i], j.gen, __ATOMIC_RELEASE);
			}
			STAT_ADD(d->l->writes, 1);
		}
		j.done_before = d->nr_done;
		d->job[s] = j;
		submit(d, s);
	}
	while (nr_busy(d, READ) + nr_busy(d, WRITE) + nr_busy(d, FLUSH) > 0)
		complete(d);
	return (NULL);
}

static void
make_images(void)
{
	static uint8_t buf[SECTORS * 512];

	memset(ledgers, 0, DISKS * sizeof(*ledgers));
	for (int i = 0; i < DISKS; i++) {
		struct disk *d = &disks[i];
		uint32_t seed = (uint32_t)rand() | 1;
		int fd;

		memset(d, 0, sizeof(*d));
		d->nr = i;
		d->l = &ledgers[i];
		d->rnd = seed;
		strcpy(d->image, "/tmp/test-disks-XXXXXX");
		CHECK((fd = mkstemp(d->image)) >= 0);
		for (uint32_t s = 0; s < SECTORS; s++)
			fill(i, s, 0, buf + s * 512);
		CHECK(write(fd, buf, sizeof(buf)) == sizeof(buf));
		close(fd);
	}
}

static void
start_drivers(void)
{
	for (int i = 0; i < DISKS; i++)
		add_disk(&disks[i]);
	for (int i = 0; i < DISKS; i++)
		CHECK(pthread_create(&disks[i].thread, NULL, drive, &disks[i]) == 0);
}

/* Every sector holds a write that was made to it, none older than a flush promised. */
static uint32_t
check_images(bool all_done)
{
	static uint8_t buf[SECTORS * 512];
	uint32_t newer = 0;

	for (int i = 0; i < DISKS; i++) {
		struct disk *d = &disks[i];
		int fd = open(d->image, O_RDONLY);

		CHECK(fd >= 0 && lseek(fd, 0, SEEK_END) == sizeof(buf));
		CHECK(pread(fd, buf, sizeof(buf), 0) == sizeof(buf));
		close(fd);
		for (uint32_t s = 0; s < SECTORS; s++) {
			uint32_t gen = gen_of(i, s, buf + s * 512);

			if (gen < d->l->safe[s] || gen > d->l->issued[s] || (all_done && gen != d->have[s])) {
				fprintf(stderr, "disk %d (%s) sector %u: write %u; flushed %u, started %u\n", i,
				    is_ahci(d) ? "AHCI" : "virtio", s, gen, d->l->safe[s], d->l->issued[s]);
				CHECK(!"the image lost a write that was flushed");
			}
			newer += gen > d->l->safe[s];
		}
	}
	return (newer);
}

static void
remove_images(void)
{
	for (int i = 0; i < DISKS; i++)
		unlink(disks[i].image);
}

enum end { FINISH, KILL, EXIT };

/* One VMM with nine disks in a process of its own. */
static void
vmm(struct plan p, enum end end)
{
	uint64_t requests = 0;
	uint32_t writes = 0, flushes = 0, restarts = 0;
	double start = now_s();
	int status;
	pid_t pid;

	plan = p;
	fflush(stdout);
	CHECK((pid = fork()) >= 0);
	if (pid == 0) {
		alarm(100);
		start_drivers();
		if (end == FINISH) {
			for (int i = 0; i < DISKS; i++) {
				pthread_join(disks[i].thread, NULL);
				requests += disks[i].requests;
			}
			check_images(true);
			printf("  %llu requests in %.1f s\n", (unsigned long long)requests, now_s() - start);
		} else
			usleep((useconds_t)(rand() % (150000 * scale)));
		if (end == KILL)
			kill(getpid(), SIGKILL);
		exit(0);
	}
	CHECK(waitpid(pid, &status, 0) == pid);
	if (end == KILL ? !WIFSIGNALED(status) || WTERMSIG(status) != SIGKILL : status != 0) {
		fprintf(stderr, "the VMM ended with status %#x\n", status);
		CHECK(!"the VMM died");
	}
	for (int i = 0; i < DISKS; i++) {
		writes += ledgers[i].writes;
		flushes += ledgers[i].flushes;
		restarts += ledgers[i].restarts;
	}
	uint32_t newer = check_images(false);
	if (end == FINISH)
		printf("  %u writes, %u flushes, %u restarts\n", writes, flushes, restarts);
	else {
		static uint32_t rounds, w, f, n;
		rounds++, w += writes, f += flushes, n += newer;
		if (rounds % 10 == 0)
			printf("  %u so far: %u writes, %u flushes, %u sectors newer than the last flush\n", rounds, w, f, n);
	}
}

static void
test_nine_disks(void)
{
	make_images();
	vmm((struct plan){ (uint32_t)(6000 / scale), 3, 20, 0 }, FINISH);
	remove_images();
}

static void
test_restarts(void)
{
	make_images();
	vmm((struct plan){ (uint32_t)(4000 / scale), 6, 20, 150 }, FINISH);
	remove_images();
}

static void
test_ended(enum end end)
{
	for (int i = 0; i < 40 / scale; i++) {
		srand((unsigned)i);
		make_images();
		vmm((struct plan){ 0, 0, 10, i % 4 == 3 ? 200 : 0 }, end);
		remove_images();
	}
}

int
main(void)
{
	setvbuf(stdout, NULL, _IOLBF, 0);
	if (getenv("TEST_SCALE") != NULL)
		scale = atoi(getenv("TEST_SCALE"));
	ledgers = mmap(NULL, DISKS * sizeof(*ledgers), PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	CHECK(ledgers != MAP_FAILED);
	RUN(test_nine_disks());
	RUN(test_restarts());
	RUN(test_ended(KILL));
	RUN(test_ended(EXIT));
	return (0);
}
