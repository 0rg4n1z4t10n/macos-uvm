/*
 * A guest that does anything to a legacy virtio device: registers, queues
 * anywhere, loops, indirect tables, any address and length. Built once for
 * each device (DEV_blk, DEV_rnd, ...).
 */
#include "../testvm.h"
#include "fuzz.h"
#include <fcntl.h>
#include <signal.h>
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

#ifdef DEV_fs
extern const void *test_pci_de_vfs;
const char *uvm_vsock_dir(uint32_t *cid);
const char *uvm_vsock_dir(uint32_t *cid) { *cid = 0; return (NULL); }

static void
device_init(void)
{
	static char dir[] = "/tmp/fuzz-dev-XXXXXX";
	char opts[64], path[64];

	CHECK(mkdtemp(dir) != NULL);
	snprintf(path, sizeof(path), "%s/f", dir);
	close(open(path, O_WRONLY | O_CREAT, 0644));
	snprintf(opts, sizeof(opts), "ro,tag=t,path=%s", dir);
	dev = vm_add_device(test_pci_de_vfs, opts);
	unlink(path);
	rmdir(dir);
}

static void device_check(void) { }
static void host_action(struct in *in) { (void)in; usleep(100); }

static uint32_t
header(struct in *in, uint8_t *h)
{
	uint32_t len = 40 + in8(in);

	memset(h, 0, 40);
	memcpy(h, &len, 4);
	h[4] = in8(in) & 63;
	h[8] = 1;
	h[16] = in8(in) & 3;
	return (40);
}
#endif

#if defined(DEV_console) || defined(DEV_sock)
#include <errno.h>
#include <sys/socket.h>
#include <sys/un.h>

static char dir[] = "/tmp/fuzz-dev-XXXXXX";
static int peers[4] = { -1, -1, -1, -1 };

static int
unix_socket(const char *name, bool listener)
{
	struct sockaddr_un un = { .sun_family = AF_UNIX };
	int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK, 0);

	snprintf(un.sun_path, sizeof(un.sun_path), "%s/%s", dir, name);
	if (listener) {
		CHECK(bind(fd, (void *)&un, sizeof(un)) == 0 && listen(fd, 16) == 0);
	} else if (connect(fd, (void *)&un, sizeof(un)) != 0) {
		close(fd);
		fd = -1;
	}
	return (fd);
}

static void
peer_drop(int i)
{
	if (peers[i] >= 0)
		close(peers[i]);
	peers[i] = -1;
}

/* A program on the host that writes, reads, or hangs up. */
static void
peer_action(struct in *in, int i, uint8_t op)
{
	static char buf[65536];

	switch (op & 7) {
	case 0: (void)!send(peers[i], buf, in16(in), MSG_NOSIGNAL); break;
	case 1: (void)!read(peers[i], buf, sizeof(buf)); break;
	case 2: shutdown(peers[i], (op >> 3) % 3); break;
	case 3: peer_drop(i); break;
	}
	usleep(100);
}
#endif

#ifdef DEV_console
extern const void *test_pci_de_vcon;

static void
device_init(void)
{
	char opts[256];

	CHECK(mkdtemp(dir) != NULL);
	snprintf(opts, sizeof(opts), "a=%s/a,b=%s/b,multiport", dir, dir);
	dev = vm_add_device(test_pci_de_vcon, opts);
}

static void device_check(void) { for (int i = 0; i < 4; i++) peer_drop(i); }

static void
host_action(struct in *in)
{
	uint8_t op = in8(in);
	int i = op >> 6;

	if (peers[i] < 0)
		peers[i] = unix_socket(i & 1 ? "b" : "a", false);
	peer_action(in, i, op);
}

static uint32_t
header(struct in *in, uint8_t *h)
{
	memset(h, 0, 8);
	h[0] = in8(in) & 3;
	h[4] = in8(in) & 7;
	h[6] = in8(in) & 1;
	return (8);
}
#endif

#ifdef DEV_sock
extern const void *test_pci_de_vsock;
static int listener;

static void
device_init(void)
{
	char opts[256];

	CHECK(mkdtemp(dir) != NULL);
	snprintf(opts, sizeof(opts), "guest_cid=3,path=%s,guest_forwards=1025", dir);
	dev = vm_add_device(test_pci_de_vsock, opts);
	listener = unix_socket("00000002.00000400", true);
}

static void device_check(void) { for (int i = 0; i < 4; i++) peer_drop(i); }

static void
host_action(struct in *in)
{
	uint8_t op = in8(in);
	int i = op >> 6;

	if (peers[i] < 0 && (peers[i] = accept4(listener, NULL, NULL, SOCK_NONBLOCK)) < 0) {
		peers[i] = unix_socket(i & 1 ? "00000003.00000401" : "connect", false);
		if ((i & 1) == 0)
			(void)!send(peers[i], "00000003.00000402\n", 18, MSG_NOSIGNAL);
	}
	peer_action(in, i, op);
}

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
#include "../net_host.h"
static void device_init(void) { dev = net_add_device(); }
static void device_check(void) { }

static void
host_action(struct in *in)
{
	uint8_t frame[2048];

	memset(frame, 0x55, sizeof(frame));
	net_send(frame, 1 + in16(in) % 1518);
	while (net_recv(frame, sizeof(frame)) > 0)
		;
	usleep(50);
}

static uint32_t header(struct in *in, uint8_t *h) { memset(h, 0, 12); h[0] = in8(in); return (12); }
#endif

int
LLVMFuzzerInitialize(int *argc, char ***argv)
{
	(void)argc, (void)argv;
	signal(SIGPIPE, SIG_IGN);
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
		case 0: {
			int reg = in8(&in) & 127, bytes = sizes[q & 3];

			vio_write(dev, reg, bytes, in32(&in) & (uint32_t)(~0ull >> (64 - 8 * bytes)));
			break;
		}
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
