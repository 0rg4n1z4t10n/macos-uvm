/*
 * A guest that does anything to a legacy virtio device: registers, queues
 * anywhere, loops, indirect tables, any address and length. Built once for
 * each device (DEV_blk, DEV_rnd, ...).
 */
#include "../testvm.h"
#include "fuzz.h"
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#define QUEUES 8
#define QBASE(q) (0x10000u + (uint32_t)(q) * 0x4000)
#define IND(i) (0x40000u + (uint32_t)(i) * 0x400)
#define DATA 0x50000u

static struct vm_dev *dev;

#ifdef DEV_blk
#define IMAGE_SIZE (4u << 20)
extern const void *test_pci_de_vblk;
static char image[] = "/tmp/fuzz-blk-XXXXXX";
static int image_fd;

static void
device_init(void)
{
	image_fd = mkstemp(image);
	CHECK(image_fd >= 0 && ftruncate(image_fd, IMAGE_SIZE) == 0);
	dev = vm_add_device(test_pci_de_vblk, image);
	unlink(image);
}

static void
device_check(void)
{
	struct stat st;

	CHECK(fstat(image_fd, &st) == 0 && st.st_size == IMAGE_SIZE);
}

static void host_action(struct in *in) { (void)in; usleep(100); }

static uint32_t
header(struct in *in, uint8_t *h)
{
	static const uint8_t types[] = { 0, 1, 4, 5, 8, 11, 13, 2 };
	uint8_t t = in8(in);
	uint64_t sector = in16(in) & 0x3fff;

	memset(h, 0, 16);
	h[0] = types[t & 7];
	if (t & 0x40)
		sector = in64(in);
	memcpy(h + 8, &sector, 8);
	return (16);
}
#endif

#ifdef DEV_rnd
extern const void *test_pci_de_vrnd;
static void device_init(void) { dev = vm_add_device(test_pci_de_vrnd, ""); }
static void device_check(void) { }
static void host_action(struct in *in) { (void)in; }
static uint32_t header(struct in *in, uint8_t *h) { in_bytes(in, h, 8); return (8); }
#endif

#ifdef DEV_console
extern const void *test_pci_de_vcon;
static int host[2];

static void
device_init(void)
{
	static const char *ports[] = { "a", "b" };
	char opts[256], dir[] = "/tmp/fuzz-con-XXXXXX";

	CHECK(mkdtemp(dir) != NULL);
	snprintf(opts, sizeof(opts), "a=%s/a,b=%s/b", dir, dir);
	(void)ports;
	dev = vm_add_device(test_pci_de_vcon, opts);
	host[0] = host[1] = -1;
}
static void device_check(void) { }
static void host_action(struct in *in) { (void)in; }
static uint32_t header(struct in *in, uint8_t *h) { h[0] = in8(in) & 3; memset(h + 1, 0, 3); h[4] = in8(in) & 7; h[5] = 0; h[6] = in8(in) & 1; h[7] = 0; return (8); }
#endif

#ifdef DEV_sock
extern const void *test_pci_de_vsock;
static void
device_init(void)
{
	char opts[256], dir[] = "/tmp/fuzz-sock-XXXXXX";

	CHECK(mkdtemp(dir) != NULL);
	snprintf(opts, sizeof(opts), "guest_cid=3,path=%s,guest_forwards=1024;1025", dir);
	dev = vm_add_device(test_pci_de_vsock, opts);
}
static void device_check(void) { }
static void host_action(struct in *in) { (void)in; usleep(200); }
static uint32_t
header(struct in *in, uint8_t *h)
{
	uint64_t cid = 3, hostcid = 2;
	uint32_t v;

	memset(h, 0, 44);
	memcpy(h, &cid, 8);
	memcpy(h + 8, &hostcid, 8);
	v = 1024 + (in8(in) & 3); memcpy(h + 16, &v, 4);
	v = 1024 + (in8(in) & 3); memcpy(h + 20, &v, 4);
	v = in16(in); memcpy(h + 24, &v, 4);
	h[28] = 1;
	h[30] = in8(in) & 15;
	v = in8(in) & 3; memcpy(h + 32, &v, 4);
	v = in32(in); memcpy(h + 36, &v, 4);
	v = in16(in); memcpy(h + 40, &v, 4);
	return (44);
}
#endif

#ifdef DEV_net
extern const void *test_pci_de_vnet_tap;
extern int tap_host_fd;
static void device_init(void) { dev = vm_add_device(test_pci_de_vnet_tap, "tap0"); CHECK(dev != NULL); }
static void device_check(void) { }
static void
host_action(struct in *in)
{
	uint8_t frame[2048];
	size_t len = in16(in) & 2047;

	memset(frame, 0x55, sizeof(frame));
	(void)!write(tap_host_fd, frame, len);
	char d[2048];
	while (read(tap_host_fd, d, sizeof(d)) > 0)
		;
}
static uint32_t header(struct in *in, uint8_t *h) { in_bytes(in, h, 12); return (12); }
#endif

int
LLVMFuzzerInitialize(int *argc, char ***argv)
{
	(void)argc, (void)argv;
	fuzz_quiet();
	if (getenv("FUZZ_MSIX") != NULL)
		setenv("TEST_MSIX", "1", 1);
	device_init();
	CHECK(dev != NULL);
	return (0);
}

static uint64_t
address(struct in *in, uint8_t how)
{
	switch (how & 7) {
	case 0: return (in64(in));
	case 1: return (RAM_SIZE - in8(in));
	default: return (DATA + in16(in) * 4u);
	}
}

/* Descriptors of one request, from 'first', in a table of 'size'. */
static void
chain(struct in *in, uint64_t table, unsigned first, unsigned size)
{
	unsigned n = in8(in) & 15, i = first;

	for (unsigned k = 0; k <= n; k++) {
		struct virtio_desc d;
		uint8_t how = in8(in);

		d.vd_addr = address(in, how);
		d.vd_len = how & 0x80 ? in32(in) : k == n ? 1 : in8(in) * 16u;
		d.vd_flags = (uint16_t)((k < n ? VRING_DESC_F_NEXT : 0) |
		    (how & 0x40 ? VRING_DESC_F_WRITE : 0));
		d.vd_next = (uint16_t)((i + 1) % size);
		if (k == 0 && (how & 0x20) == 0 && d.vd_addr < RAM_SIZE - 64) {
			d.vd_len = header(in, vm_ram + d.vd_addr);
			d.vd_flags &= (uint16_t)~VRING_DESC_F_WRITE;
		} else if (how == 0xff) {
			d.vd_next = in16(in);
			d.vd_flags = in16(in);
		} else if (how == 0xfe) {
			d.vd_addr = IND(in8(in) & 15);
			d.vd_flags |= VRING_DESC_F_INDIRECT;
			d.vd_len = in8(in) * 16u;
		}
		if (table + (i + 1) * 16 <= RAM_SIZE)
			memcpy(vm_ram + table + i * 16, &d, 16);
		i = (i + 1) % size;
	}
}

static uint16_t avail[QUEUES];

int
LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	struct in in = { data, data + size };
	static const uint8_t sizes[] = { 1, 2, 4, 4 };

	memset(avail, 0, sizeof(avail));
	memset(vm_ram + QBASE(0), 0, QBASE(QUEUES) - QBASE(0));
	vm_irq_mode(dev, IRQ_INTX);
	vio_write(dev, VTCFG_R_STATUS, 1, 0);
	/* Most inputs want a driver that got this far. */
	for (int q = 0; q < QUEUES; q++) {
		vio_write(dev, VTCFG_R_QSEL, 2, (uint32_t)q);
		if (vio_read(dev, VTCFG_R_QNUM, 2) != 0)
			vio_write(dev, VTCFG_R_PFN, 4, QBASE(q) >> VRING_PFN);
	}
	vio_write(dev, VTCFG_R_GUESTCAP, 4, 0xffffffff & ~(1u << 29));
	vio_write(dev, VTCFG_R_STATUS, 1, 7);

	for (int steps = 0; in_left(&in) && steps < 400; steps++) {
		uint8_t op = in8(&in);
		unsigned q = (op >> 4) & (QUEUES - 1);
		uint16_t qsize;

		switch (op & 15) {
		case 0:
			vio_write(dev, in8(&in) & 127, sizes[q & 3], in32(&in));
			break;
		case 1:
			(void)vio_read(dev, in8(&in) & 127, sizes[q & 3]);
			break;
		case 2: {
			uint32_t a = in32(&in) % (RAM_SIZE - 256);

			in_bytes(&in, vm_ram + a, in8(&in));
			break;
		}
		case 3:
			vio_write(dev, VTCFG_R_QSEL, 2, q);
			vio_write(dev, VTCFG_R_PFN, 4, in8(&in) & 1 ?
			    QBASE(q) >> VRING_PFN : in16(&in));
			avail[q] = 0;
			memset(vm_ram + QBASE(q), 0, 0x4000);
			break;
		case 4:
			chain(&in, IND(in8(&in) & 15), 0, 64);
			break;
		case 5:
			host_action(&in);
			break;
		case 6:
			vio_write(dev, VTCFG_R_STATUS, 1, in8(&in));
			break;
		case 7:
			vm_irq_mode(dev, in8(&in) % 3);
			break;
		default: {
			struct vring_avail *a;

			vio_write(dev, VTCFG_R_QSEL, 2, q);
			qsize = (uint16_t)vio_read(dev, VTCFG_R_QNUM, 2);
			if (qsize == 0)
				break;
			a = (void *)(vm_ram + QBASE(q) + 16u * qsize);
			uint16_t first = in8(&in) % qsize;

			chain(&in, QBASE(q), first, qsize);
			a->va_ring[avail[q]++ % qsize] = first;
			__atomic_store_n(&a->va_idx, avail[q], __ATOMIC_RELEASE);
			if ((op & 1) == 0)
				vio_write(dev, VTCFG_R_QNOTIFY, 2, q);
			break;
		}
		}
	}
	vio_write(dev, VTCFG_R_STATUS, 1, 0);
	device_check();
	return (0);
}
