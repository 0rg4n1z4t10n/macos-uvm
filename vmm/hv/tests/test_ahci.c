/*
 * pci_ahci.c and block_if.c on a raw image: data arrives where it belongs,
 * and commands that make no sense end in an error the driver can clear.
 */
#include "ahci.h"
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <sys/stat.h>
#include <unistd.h>

#define SECTORS 16384u
#define SIZE (SECTORS * 512u)
#define DMA 0x20000u	/* per slot */

enum { READ_DMA = 0x25, WRITE_DMA = 0x35, READ_NCQ = 0x60, WRITE_NCQ = 0x61, FLUSH = 0xea, IDENTIFY = 0xec };

extern const void *test_pci_de_ahci_hd, *test_pci_de_ahci_cd;
static char image[] = "/tmp/test-ahci-XXXXXX";
static int image_fd, scale = 1;
static struct ahci_drv hd, cd;
static uint64_t dma;

static uint8_t *data(int s) { return (vm_ram + dma + (uint32_t)s * DMA); }

static bool
wait_clear(struct ahci_drv *a, uint32_t reg, uint32_t bits)
{
	double end = now_s() + 5;

	while (port_get(a, reg) & bits)
		if (now_s() > end || (port_get(a, AHCI_P_IS) &
		    (AHCI_P_IX_TFE | AHCI_P_IX_HBF)) != 0)
			return (false);
	return (true);
}

static void
port_stop(struct ahci_drv *a)
{
	double end = now_s() + 5;

	port_put(a, AHCI_P_CMD, AHCI_P_CMD_SUD | AHCI_P_CMD_POD | AHCI_P_CMD_FRE);
	while (port_get(a, AHCI_P_CMD) & AHCI_P_CMD_CR)
		CHECK(now_s() < end);
	CHECK(port_get(a, AHCI_P_CI) == 0 && port_get(a, AHCI_P_SACT) == 0);
}

static void
port_start(struct ahci_drv *a)
{
	port_stop(a);
	port_put(a, AHCI_P_CLB, (uint32_t)a->clb);
	port_put(a, AHCI_P_CLBU, 0);
	port_put(a, AHCI_P_FB, (uint32_t)a->fb);
	port_put(a, AHCI_P_FBU, 0);
	port_put(a, AHCI_P_SERR, ~0u);
	port_put(a, AHCI_P_IS, ~0u);
	hba_put(a, AHCI_IS, ~0u);
	hba_put(a, AHCI_GHC, AHCI_GHC_AE | AHCI_GHC_IE);
	port_put(a, AHCI_P_IE, 0x7dc000ff);
	/* A command given up on leaves the drive busy. */
	port_put(a, AHCI_P_CMD, AHCI_P_CMD_SUD | AHCI_P_CMD_POD | AHCI_P_CMD_FRE | AHCI_P_CMD_CLO);
	port_put(a, AHCI_P_CMD, AHCI_P_CMD_SUD | AHCI_P_CMD_POD | AHCI_P_CMD_FRE | AHCI_P_CMD_ST);
}

static void
add(struct ahci_drv *a, const void *devemu, const char *path)
{
	a->dev = vm_add_device(devemu, path);
	CHECK(a->dev != NULL);
	a->clb = vm_alloc(4096);
	a->fb = vm_alloc(4096);
	a->ct = vm_alloc(SLOTS * CT_SIZE);
	port_start(a);
}

/* One command on its own: true if it completed without an error. */
static bool
run(struct ahci_drv *a, int s)
{
	port_put(a, AHCI_P_IS, ~0u);
	port_put(a, AHCI_P_CI, 1u << s);
	return (wait_clear(a, AHCI_P_CI, 1u << s));
}

static bool
rw(int s, uint8_t cmd, uint64_t lba, uint32_t count, int prds)
{
	uint32_t len = count * 512, part = len / (uint32_t)prds & ~1u;

	slot_cmd(&hd, s, cmd, lba, count, prds);
	for (int i = 0; i < prds; i++)
		slot_prd(&hd, s, i, dma + (uint32_t)s * DMA + (uint32_t)i * part, i + 1 < prds ? part : len - (uint32_t)i * part);
	return (true);
}

/* Reads and writes work, whatever came before. */
static void
works(void)
{
	port_start(&hd);
	pattern(7, 0, data(0), 8192);
	rw(0, WRITE_DMA, 100, 16, 3);
	CHECK(run(&hd, 0));
	memset(data(1), 0, 8192);
	rw(1, READ_DMA, 100, 16, 2);
	CHECK(run(&hd, 1) && pattern_ok(7, 0, data(1), 8192));
	CHECK((port_get(&hd, AHCI_P_TFD) & 0x89) == 0);
}

static void
test_identify(void)
{
	uint16_t id[256];

	slot_cmd(&hd, 0, IDENTIFY, 0, 0, 1);
	slot_prd(&hd, 0, 0, dma, 512);
	CHECK(run(&hd, 0));
	memcpy(id, data(0), 512);
	CHECK(id[100] == SECTORS && id[101] == 0);
	works();
}

/* All slots at once, over and over, with every sector checked. */
static void
test_queue(void)
{
	uint32_t seed[SLOTS];

	port_start(&hd);
	for (int round = 0; round < 100 / scale; round++)
		for (int w = 1; w >= 0; w--) {
			for (int s = 0; s < SLOTS; s++) {
				if (w) {
					seed[s] = (uint32_t)rand();
					pattern(seed[s], 0, data(s), 65536);
				} else
					memset(data(s), 0, 65536);
				rw(s, w ? WRITE_NCQ : READ_NCQ, (uint32_t)s * 128, 128, 1 + rand() % 60);
			}
			port_put(&hd, AHCI_P_SACT, ~0u);
			port_put(&hd, AHCI_P_CI, ~0u);
			CHECK(wait_clear(&hd, AHCI_P_SACT, ~0u));
			for (int s = 0; !w && s < SLOTS; s++)
				CHECK(pattern_ok(seed[s], 0, data(s), 65536));
		}
	slot_cmd(&hd, 3, FLUSH, 0, 0, 0);
	CHECK(run(&hd, 3));
}

/* The driver gives up on commands while the disk works on them. */
static void
test_stop(void)
{
	for (int round = 0; round < 200 / scale; round++) {
		port_start(&hd);
		for (int s = 0; s < SLOTS; s++)
			rw(s, READ_NCQ, (uint32_t)s * 256, 256, 8);
		port_put(&hd, AHCI_P_SACT, ~0u);
		port_put(&hd, AHCI_P_CI, ~0u);
		if (round & 1)
			usleep((useconds_t)(rand() % 200));
		port_stop(&hd);
		memset(data(0), 0xa5, SLOTS * DMA);
		usleep(100);
		for (uint32_t i = 0; i < SLOTS * DMA; i += 512)
			CHECK(data(0)[i] == 0xa5);
	}
	works();
}

/* A write that takes several trips to the disk is reported done only once all of it is there. */
static void
test_stop_writing(void)
{
	static const uint8_t cmds[] = { WRITE_DMA, WRITE_NCQ };
	uint8_t file[DMA];
	int done = 0, cut = 0;

	for (int round = 0; round < 600 / scale; round++) {
		uint8_t cmd = cmds[round & 1], *fis = vm_ram + hd.fb + (round & 1 ? 0x58 : 0x40);
		uint32_t seed = 1000 + (uint32_t)round;

		port_start(&hd);
		rw(0, cmd, 0, 256, 200);
		pattern(seed, 0, data(0), DMA);
		memset(vm_ram + hd.fb, 0, 256);
		port_put(&hd, AHCI_P_SACT, round & 1);
		port_put(&hd, AHCI_P_CI, 1);
		for (double end = now_s() + rand() % 100 * 1e-6; now_s() < end;)
			;
		port_stop(&hd);
		/* The status of the FIS that raises an interrupt. */
		bool said = (fis[1] & 0x40) != 0 && (fis[2] & 1) == 0;
		CHECK(pread(image_fd, file, DMA, 0) == DMA);
		bool there = pattern_ok(seed, 0, file, DMA);
		CHECK(there || !said);
		done += there;
		cut += !there;
	}
	printf("  %d writes done, %d cut short\n", done, cut);
	works();
}

static void
test_past_the_end(void)
{
	struct stat st;

	port_start(&hd);
	rw(0, WRITE_DMA, SECTORS - 1, 2, 1);
	CHECK(!run(&hd, 0));
	port_start(&hd);
	rw(0, READ_DMA, (1ull << 48) - 1, 2, 1);
	CHECK(!run(&hd, 0));
	works();
	CHECK(fstat(image_fd, &st) == 0 && st.st_size == SIZE);
}

/* Ports without a disk, and accesses of odd sizes. */
static void
test_registers(void)
{
	struct pci_devinst *pi = &hd.dev->pi;

	for (uint32_t port = 1; port < 6; port++) {
		uint32_t r = AHCI_OFFSET + port * AHCI_STEP;

		slot_cmd(&hd, 0, IDENTIFY, 0, 0, 1);
		slot_prd(&hd, 0, 0, dma, 512);
		hba_put(&hd, r + AHCI_P_CLB, (uint32_t)hd.clb);
		hba_put(&hd, r + AHCI_P_FB, (uint32_t)hd.fb);
		hba_put(&hd, r + AHCI_P_IE, ~0u);
		hba_put(&hd, r + AHCI_P_CMD, AHCI_P_CMD_ST | AHCI_P_CMD_FRE);
		hba_put(&hd, r + AHCI_P_CI, 1);
		CHECK((hba_get(&hd, r + AHCI_P_SSTS) & 0xf) == 0);
	}
	for (uint32_t r = 0; r < AHCI_OFFSET + 6 * AHCI_STEP; r++)
		for (int size = 1; size <= 8; size *= 2)
			(void)pi->pi_d->pe_barread(0, pi, 5, r, size);
	for (int size = 1; size <= 8; size *= 2)
		pi->pi_d->pe_barwrite(0, pi, 5, AHCI_OFFSET + AHCI_P_SCTL + 1, size, 0);
	pi->pi_d->pe_barwrite(0, pi, 5, AHCI_OFFSET + AHCI_P_CI, 1, 1);
	CHECK(port_get(&hd, AHCI_P_CI) == 0);
	works();
}

/* Pointers to nowhere and no command where one should be. */
static void
test_bad_memory(void)
{
	static const uint64_t nowhere[] = { RAM_SIZE, RAM_SIZE - 128, 1ull << 40, ~0ull << 10 };

	for (size_t i = 0; i < sizeof(nowhere) / sizeof(nowhere[0]); i++) {
		port_start(&hd);
		port_stop(&hd);
		port_put(&hd, AHCI_P_CLB, (uint32_t)nowhere[i]);
		port_put(&hd, AHCI_P_CLBU, (uint32_t)(nowhere[i] >> 32));
		port_put(&hd, AHCI_P_CMD, AHCI_P_CMD_ST | AHCI_P_CMD_FRE);
		CHECK((port_get(&hd, AHCI_P_IS) & AHCI_P_IX_HBF) != 0);
		port_put(&hd, AHCI_P_CI, 1);
		port_start(&hd);
		slot_cmd(&hd, 0, IDENTIFY, 0, 0, 1);
		slot_header(&hd, 0, 1, nowhere[i]);
		CHECK(!run(&hd, 0));
		CHECK((port_get(&hd, AHCI_P_IS) & AHCI_P_IX_HBF) != 0);
		works();
		slot_cmd(&hd, 0, IDENTIFY, 0, 0, 1);
		slot_prd(&hd, 0, 0, nowhere[i], 512);
		(void)run(&hd, 0);
		works();
		rw(0, READ_DMA, 0, 8, 2);
		slot_prd(&hd, 0, 1, nowhere[i], 2048);
		CHECK(!run(&hd, 0));
		works();
	}
	slot_cmd(&hd, 0, IDENTIFY, 0, 0, 1);
	slot_fis(&hd, 0)[0] = 0x55;
	CHECK(!run(&hd, 0));
	/* An error while the port may not write its FIS. */
	port_start(&hd);
	port_put(&hd, AHCI_P_CMD, AHCI_P_CMD_ST);
	slot_cmd(&hd, 0, 0xff, 0, 0, 0);
	port_put(&hd, AHCI_P_CI, 1);
	CHECK((port_get(&hd, AHCI_P_TFD) & 1) != 0);
	works();
}

/* PRDTs that describe less than a sector in as much as the disk takes at once. */
static void
test_tiny_prds(void)
{
	static const uint8_t cmds[] = { READ_DMA, WRITE_DMA, READ_NCQ };

	for (size_t c = 0; c < sizeof(cmds); c++) {
		port_start(&hd);
		slot_cmd(&hd, 0, cmds[c], 0, 1, 200);
		for (int i = 0; i < 200; i++)
			slot_prd(&hd, 0, i, dma, 1);
		port_put(&hd, AHCI_P_SACT, cmds[c] == READ_NCQ);
		(void)run(&hd, 0);
		CHECK((port_get(&hd, AHCI_P_TFD) & 1) != 0);
		works();
	}
}

/* A packet command of 12 bytes for the CD. */
static void
packet(int s, const uint8_t *acmd, int prds)
{
	slot_cmd(&cd, s, 0xa0, 0, 0, prds);
	memcpy(slot_fis(&cd, s) + 0x40, acmd, 12);
	slot_prd(&cd, s, 0, dma, DMA);
}

static void
test_cd(void)
{
	char path[] = "/tmp/test-ahci-XXXXXX";
	uint8_t disc[8192];
	int fd = mkstemp(path);

	pattern(3, 0, disc, sizeof(disc));
	CHECK(write(fd, disc, sizeof(disc)) == sizeof(disc));
	add(&cd, test_pci_de_ahci_cd, path);
	unlink(path);

	packet(0, (uint8_t[12]){ 0x28, 0, 0, 0, 0, 1, 0, 0, 2 }, 1);
	CHECK(run(&cd, 0) && memcmp(data(0), disc + 2048, 4096) == 0);
	packet(0, (uint8_t[12]){ 0xa8, 0, 0, 0, 0, 2, 0, 0, 0, 1 }, 1);
	CHECK(run(&cd, 0) && memcmp(data(0), disc + 4096, 2048) == 0);
	/* No sectors, twice in a row: the first must not leave anything behind. */
	for (int i = 0; i < 2; i++) {
		packet(0, (uint8_t[12]){ 0x28, 0, 0, 0, 0, 1 }, 1);
		CHECK(run(&cd, 0));
	}
	/* 2^21 sectors and one more, and 2^20 of them. */
	packet(1, (uint8_t[12]){ 0xa8, 0, 0, 0, 0, 0, 0, 0x20, 0, 1 }, 1);
	CHECK(!run(&cd, 1));
	port_start(&cd);
	packet(1, (uint8_t[12]){ 0xa8, 0, 0, 0, 0, 0, 0, 0x10, 0, 0 }, 1);
	CHECK(!run(&cd, 1));
	port_start(&cd);
	/* A disk's command. */
	slot_cmd(&cd, 0, READ_DMA, 0, 8, 1);
	slot_prd(&cd, 0, 0, dma, 4096);
	CHECK(!run(&cd, 0));
	port_start(&cd);
	packet(0, (uint8_t[12]){ 0x28, 0, 0, 0, 0, 0, 0, 0, 4 }, 1);
	CHECK(run(&cd, 0) && memcmp(data(0), disc, sizeof(disc)) == 0);
}

/* What the guest can change while the disk is busy with it. */
__attribute__((unused)) static void
test_changed_in_flight(void)
{
	/* More than one trip to the disk: 33 buffers each. */
	for (int round = 0; round < 200 / scale; round++) {
		port_start(&hd);
		rw(0, READ_DMA, 0, 256, 200);
		port_put(&hd, AHCI_P_CI, 1);
		if (round & 1)
			usleep((useconds_t)(rand() % 100));
		slot_header(&hd, 0, 0xffff, 0);
		port_put(&hd, AHCI_P_CMD, AHCI_P_CMD_FRE);
		port_put(&hd, AHCI_P_CLB, RAM_SIZE);
		port_put(&hd, AHCI_P_CMD, AHCI_P_CMD_FRE | AHCI_P_CMD_ST);
		port_stop(&hd);
	}
	/* TRIM of one block, which grows. */
	for (int round = 0; round < 200 / scale; round++) {
		uint64_t range = 1ull << 48 | 8;

		port_start(&hd);
		slot_cmd(&hd, 0, 0x06, 0, 1, 1);
		slot_fis(&hd, 0)[3] = 1;
		slot_prd(&hd, 0, 0, dma, 512);
		for (int i = 0; i < 64; i++)
			memcpy(data(0) + i * 8, &range, 8);
		port_put(&hd, AHCI_P_CI, 1);
		slot_fis(&hd, 0)[12] = 0xff;
		usleep(50);
	}
	works();
}

/* The next operating system resets the controller with commands in flight. */
static void
test_controller_reset(void)
{
	for (int round = 0; round < 200 / scale; round++) {
		port_start(&hd);
		for (int s = 0; s < SLOTS; s++)
			rw(s, READ_NCQ, (uint32_t)s * 256, 256, 100);
		port_put(&hd, AHCI_P_SACT, ~0u);
		port_put(&hd, AHCI_P_CI, ~0u);
		if (round & 1)
			usleep((useconds_t)(rand() % 200));
		hba_put(&hd, AHCI_GHC, AHCI_GHC_AE | AHCI_GHC_HR);
		CHECK((hba_get(&hd, AHCI_GHC) & AHCI_GHC_HR) == 0);
		CHECK((port_get(&hd, AHCI_P_CMD) & AHCI_P_CMD_CR) == 0);
		CHECK(port_get(&hd, AHCI_P_CI) == 0 && port_get(&hd, AHCI_P_SACT) == 0);
		memset(data(0), 0xa5, SLOTS * DMA);
		memset(vm_ram + hd.fb, 0xa5, 256);
		usleep(100);
		for (uint32_t i = 0; i < SLOTS * DMA; i += 512)
			CHECK(data(0)[i] == 0xa5);
		for (int i = 0; i < 256; i++)
			CHECK(vm_ram[hd.fb + (uint32_t)i] == 0xa5);
	}
	works();
}

int
main(void)
{
	setvbuf(stdout, NULL, _IOLBF, 0);
	if (getenv("TEST_SCALE") != NULL)
		scale = atoi(getenv("TEST_SCALE"));
	alarm(100);
	image_fd = mkstemp(image);
	CHECK(image_fd >= 0 && ftruncate(image_fd, SIZE) == 0);
	add(&hd, test_pci_de_ahci_hd, image);
	dma = vm_alloc(SLOTS * DMA);
	RUN(test_identify());
	RUN(test_queue());
	RUN(test_stop());
	RUN(test_stop_writing());
	RUN(test_past_the_end());
	RUN(test_registers());
	RUN(test_bad_memory());
	RUN(test_tiny_prds());
	RUN(test_cd());
#ifndef __SANITIZE_THREAD__	/* It is a race. */
	RUN(test_changed_in_flight());
#endif
	RUN(test_controller_reset());
	unlink(image);
	_exit(0);
}
