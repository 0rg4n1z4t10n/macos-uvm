/* The device as a PCI function, and a guest that writes anything anywhere. */
#include "testvm.h"
#include <errno.h>
#include <signal.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#define CID 0x7ffffff0
#define HOST_PORT 0x5678

static char dir[] = "/tmp/pci-test-XXXXXX";
static double garbage_seconds = 5;

struct hdr {
	uint64_t src_cid, dst_cid;
	uint32_t src_port, dst_port, len;
	uint16_t type, op;
	uint32_t flags, buf_alloc, fwd_cnt;
} __attribute__((packed));

static struct gvq rxq, txq, evq;
static uint64_t rx, tx;

static int
unix_socket(const char *name, bool listener)
{
	struct sockaddr_un un = { .sun_family = AF_UNIX };
	struct timeval tv = { .tv_sec = 20 };
	int fd = socket(AF_UNIX, SOCK_STREAM, 0);

	snprintf(un.sun_path, sizeof(un.sun_path), "%s/%s", dir, name);
	if (listener)
		CHECK(bind(fd, (void *)&un, sizeof(un)) == 0 && listen(fd, 16) == 0);
	else
		CHECK(connect(fd, (void *)&un, sizeof(un)) == 0);
	setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
	return (fd);
}

static unsigned long
interrupts(uint32_t vector)
{
	return (STAT(vm.by_intid[FIRST_INTID + vector]));
}

/* A driver that polls. */

static void
driver_up(void)
{
	vio_negotiate(&vm, 0);
	CHECK(mmio_read(vm.config, 8) == CID);
	rxq.want = txq.want = 16;
	gvq_setup(&rxq, &vm, 0);
	gvq_setup(&txq, &vm, 1);
	gvq_setup(&evq, &vm, 2);
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 15);
	for (int i = 0; i < 16; i++)
		CHECK(gvq_add(&rxq, &(struct gseg) { rx + i * 4096u, 4096, true }, 1,
			      vm_ram + rx + i * 4096));
	mmio_write(rxq.notify, 2, 0);
}

static void
driver_send(uint16_t op, uint32_t sport, uint32_t dport, const char *data)
{
	struct hdr h = { CID, 2, sport, dport, (uint32_t)strlen(data), 1, op, 0, 65536, 0 };
	uint32_t len;

	memcpy(vm_ram + tx, &h, sizeof(h));
	memcpy(vm_ram + tx + 64, data, h.len);
	CHECK(gvq_add(&txq, (struct gseg[]) { { tx, sizeof(h), false }, { tx + 64, h.len, false } },
		      h.len ? 2 : 1, vm_ram));
	mmio_write(txq.notify, 2, 1);
	for (int i = 0; gvq_get(&txq, &len) == NULL; i++) {
		CHECK(i < 20000);
		usleep(1000);
	}
	CHECK(len == 0);
}

/* The next message with this op, skipping credit updates and requests that come again because this test was slow to answer. */
static struct hdr
driver_receive(uint16_t op, char *data)
{
	for (int i = 0; i < 20000; i++) {
		uint32_t len;
		char *at = gvq_get(&rxq, &len);
		struct hdr h;

		if (at == NULL) {
			usleep(1000);
			continue;
		}
		memcpy(&h, at, sizeof(h));
		CHECK(len == sizeof(h) + h.len && h.src_cid == 2 && h.dst_cid == CID);
		if (data != NULL)
			memcpy(data, at + sizeof(h), h.len);
		CHECK(gvq_add(&rxq, &(struct gseg) { (uint64_t)((uint8_t *)at - vm_ram), 4096, true }, 1, at));
		mmio_write(rxq.notify, 2, 0);
		if (h.op == op)
			return (h);
		CHECK(h.op == 6 || h.op == 1);
	}
	CHECK(!"no message");
	abort();
}

static void
both_ways(void)
{
	char buf[4096], name[32];
	struct hdr h;
	int fd, l;

	fd = unix_socket("connect", false);
	snprintf(buf, sizeof(buf), "%08x.%08x\n", CID, 1024);
	CHECK(write(fd, buf, 18) == 18);
	h = driver_receive(1, NULL);
	CHECK(h.dst_port == 1024);
	driver_send(2, 1024, h.src_port, "");
	CHECK(write(fd, "ping", 4) == 4);
	h = driver_receive(5, buf);
	CHECK(h.len == 4 && memcmp(buf, "ping", 4) == 0);
	driver_send(5, 1024, h.src_port, "pong!");
	CHECK(read(fd, buf, 100) == 5 && memcmp(buf, "pong!", 5) == 0);
	close(fd);
	h = driver_receive(4, NULL);
	driver_send(3, 1024, h.src_port, "");

	snprintf(name, sizeof(name), "00000002.%08x", HOST_PORT);
	l = unix_socket(name, true);
	driver_send(1, 77, HOST_PORT, "");
	driver_receive(2, NULL);
	fd = accept(l, NULL, NULL);
	CHECK(fd >= 0);
	driver_send(5, 77, HOST_PORT, "out");
	CHECK(read(fd, buf, 100) == 3 && memcmp(buf, "out", 3) == 0);
	CHECK(write(fd, "back", 4) == 4);
	CHECK(driver_receive(5, buf).len == 4 && memcmp(buf, "back", 4) == 0);
	driver_send(3, 77, HOST_PORT, "");
	CHECK(read(fd, buf, 1) == 0);
	close(fd);
	close(l);
	snprintf(buf, sizeof(buf), "%s/%s", dir, name);
	unlink(buf);
}

/* Tests */

static void
test_bus(void)
{
	uint64_t v = 0;

	for (uint64_t f = 0; f < 0x10000; f++) {
		uint64_t at = ECAM + (f << 12);

		if (at == DEVICE || (f == 0 && getenv("UVM_PCI_BRIDGE")))
			continue;
		CHECK(mmio_read(at, 4) == 0xffffffff);
	}
	if (getenv("UVM_PCI_BRIDGE")) {
		CHECK(mmio_read(ECAM + PCI_CLASS_REVISION, 4) == 0x06000000);
		mmio_write(ECAM + PCI_BASE_ADDRESS_0, 4, 0xffffffff);
		CHECK(mmio_read(ECAM + PCI_BASE_ADDRESS_0, 4) == 0);
	}
	CHECK(mmio_read(DEVICE + 0x100, 4) == 0);
	CHECK(mmio_read(ECAM, 8) == ~0ull || getenv("UVM_PCI_BRIDGE"));
	CHECK(!pci_access(ECAM - 1, 1, false, &v) && !pci_access(ECAM + 0x10000000, 4, false, &v) == false);
	CHECK(!pci_access(MEM + MEM_SIZE, 4, false, &v) && !pci_access(0, 4, true, &v));
	CHECK(!pci_access(~0ull, 8, false, &v) && !pci_access(RAM_BASE, 4, false, &v));
	for (unsigned size = 0; size < 20; size++) {
		v = 0;
		CHECK(pci_access(DEVICE + 0xffd, size, false, &v));
	}
	/* Status and identity can't be written. */
	cfg_write(PCI_VENDOR_ID, 4, 0);
	cfg_write(PCI_COMMAND, 4, 0xffffffff);
	CHECK(cfg_read(PCI_VENDOR_ID, 4) == 0x10531af4);
	CHECK(cfg_read(PCI_STATUS, 2) == PCI_STATUS_CAP_LIST);
	CHECK((cfg_read(PCI_COMMAND, 2) & PCI_COMMAND_IO) == 0);
	cfg_write(PCI_COMMAND, 2, PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
}

static void
test_bar(void)
{
	uint64_t old = vm.bar;

	CHECK(vio_read(VIRTIO_PCI_COMMON_NUMQ, 2) == 3);
	cfg_write(PCI_COMMAND, 2, 0);
	CHECK(mmio_read(old, 4) == 0xffffffff);
	cfg_write(PCI_COMMAND, 2, PCI_COMMAND_MEMORY);
	CHECK(vio_read(VIRTIO_PCI_COMMON_NUMQ, 2) == 3);
	vm_enumerate(MEM + MEM_SIZE - 0x10000);
	CHECK(mmio_read(old + VIRTIO_PCI_COMMON_NUMQ, 2) == 0xffff);
	CHECK(vio_read(VIRTIO_PCI_COMMON_NUMQ, 2) == 3);
	CHECK(mmio_read(vm.bar + 0x7000, 8) == 0);
	CHECK(mmio_read(vm.bar + 0x8000, 8) == ~0ull);
	CHECK(mmio_read(vm.bar + 0x7ffc, 8) == ~0ull);
}

static void
test_registers(void)
{
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 0);
	/* What was not offered can't be had. */
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 3);
	vio_write(VIRTIO_PCI_COMMON_GFSELECT, 4, 0);
	vio_write(VIRTIO_PCI_COMMON_GF, 4, 1u << 29);
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 11);
	CHECK(vio_read(VIRTIO_PCI_COMMON_STATUS, 1) == 3);
	vio_write(VIRTIO_PCI_COMMON_DFSELECT, 4, 2);
	CHECK(vio_read(VIRTIO_PCI_COMMON_DF, 4) == 0);

	vio_negotiate(&vm, 0);
	vio_write(VIRTIO_PCI_COMMON_GFSELECT, 4, 1);
	vio_write(VIRTIO_PCI_COMMON_GF, 4, 0);
	CHECK(vio_read(VIRTIO_PCI_COMMON_GF, 4) == 1);
	CHECK(vio_read(VIRTIO_PCI_COMMON_CFGGENERATION, 1) == 0);

	vio_write(VIRTIO_PCI_COMMON_Q_SELECT, 2, 3);
	CHECK(vio_read(VIRTIO_PCI_COMMON_Q_SIZE, 2) == 0);
	vio_write(VIRTIO_PCI_COMMON_Q_ENABLE, 2, 1);
	CHECK(vio_read(VIRTIO_PCI_COMMON_Q_ENABLE, 2) == 0);

	for (uint32_t q = 0; q < 3; q++) {
		vio_write(VIRTIO_PCI_COMMON_Q_SELECT, 2, q);
		CHECK(vio_read(VIRTIO_PCI_COMMON_Q_SELECT, 2) == q);
		CHECK(vio_read(VIRTIO_PCI_COMMON_Q_NOFF, 2) == q);
		CHECK(vio_read(VIRTIO_PCI_COMMON_Q_MSIX, 2) == VIRTIO_MSI_NO_VECTOR);
		vio_write(VIRTIO_PCI_COMMON_Q_MSIX, 2, 4);
		CHECK(vio_read(VIRTIO_PCI_COMMON_Q_MSIX, 2) == VIRTIO_MSI_NO_VECTOR);
		vio_write(VIRTIO_PCI_COMMON_Q_MSIX, 2, 0);
		CHECK(vio_read(VIRTIO_PCI_COMMON_Q_MSIX, 2) == 0);
		uint32_t size = vio_read(VIRTIO_PCI_COMMON_Q_SIZE, 2);
		vio_write(VIRTIO_PCI_COMMON_Q_SIZE, 2, 3);
		vio_write(VIRTIO_PCI_COMMON_Q_SIZE, 2, 0);
		vio_write(VIRTIO_PCI_COMMON_Q_SIZE, 2, 2 * size);
		CHECK(vio_read(VIRTIO_PCI_COMMON_Q_SIZE, 2) == size);

		/* Descriptors past the end, a used ring just past it, one at an odd address. */
		static const uint64_t bad[][3] = {
			{ RAM_SIZE - 16, 0x1000, 0x2000 }, { 0, 0x1000, RAM_SIZE - 8 },
			{ 0, 0x1000, 0x2002 }, { 0, 0x1001, 0x2000 }, { 8, 0x1000, 0x2000 },
			{ 0xfffffffffffffff0 - RAM_BASE, 0x1000, 0x2000 }, { 0, 0x1000, 0x2000 },
		};
		for (size_t i = 0; i < nitems(bad); i++) {
			for (int part = 0; part < 3; part++)
				mmio_write(vm.common + VIRTIO_PCI_COMMON_Q_DESCLO + part * 8u, 8,
					   RAM_BASE + bad[i][part]);
			CHECK(mmio_read(vm.common + VIRTIO_PCI_COMMON_Q_USEDLO, 8) == RAM_BASE + bad[i][2]);
			/* As macOS 11.0's driver writes it. */
			if (i == nitems(bad) - 1)
				vio_write(VIRTIO_PCI_COMMON_Q_USEDHI, 4, 0);
			vio_write(VIRTIO_PCI_COMMON_Q_ENABLE, 2, 1);
			CHECK(vio_read(VIRTIO_PCI_COMMON_Q_ENABLE, 2) == (i == nitems(bad) - 1));
		}
		CHECK(mmio_read(vm.common + VIRTIO_PCI_COMMON_Q_USEDLO, 8) == RAM_BASE + 0x2000);
		/* An enabled queue stays as it is. */
		vio_write(VIRTIO_PCI_COMMON_Q_SIZE, 2, 1);
		vio_write(VIRTIO_PCI_COMMON_Q_DESCLO, 4, 0);
		vio_write(VIRTIO_PCI_COMMON_Q_ENABLE, 2, 0);
		CHECK(vio_read(VIRTIO_PCI_COMMON_Q_SIZE, 2) == size);
		CHECK(vio_read(VIRTIO_PCI_COMMON_Q_ENABLE, 2) == 1);
	}
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 0);
	CHECK(vio_read(VIRTIO_PCI_COMMON_GF, 4) == 0);
	CHECK(vio_read(VIRTIO_PCI_COMMON_Q_SELECT, 2) == 0);
	CHECK(vio_read(VIRTIO_PCI_COMMON_Q_ENABLE, 2) == 0);
	CHECK(vio_read(VIRTIO_PCI_COMMON_Q_DESCLO, 4) == 0);
	CHECK(vio_read(VIRTIO_PCI_COMMON_Q_MSIX, 2) == VIRTIO_MSI_NO_VECTOR);

	/* Any width will do. */
	mmio_write(vm.common + 0x11, 1, 0xff);
	CHECK(vio_read(VIRTIO_PCI_COMMON_MSIX, 2) == VIRTIO_MSI_NO_VECTOR);
	vio_write(VIRTIO_PCI_COMMON_Q_SELECT, 2, 1);
	CHECK(mmio_read(vm.common + 0x12, 2) == 3 && mmio_read(vm.common + 0x10, 8) == 0x000100000003ffff);
	CHECK((uint32_t)mmio_read(vm.common + 0x17, 2) == 0 && mmio_read(vm.common + 0x35, 8) == 0);
	CHECK(mmio_read(vm.config, 1) == (CID & 0xff) && mmio_read(vm.config + 3, 1) == CID >> 24);
	CHECK(mmio_read(vm.config + 4, 8) == 0);
	mmio_write(vm.config, 8, 0);
	CHECK(mmio_read(vm.config, 8) == CID);
}

static void
test_window(void)
{
	int w = vm.cap_window;

	CHECK(cfg_read(w + 16, 4) == 0);
	cfg_write(w + 4, 1, 0);
	cfg_write(w + 8, 4, (uint32_t)(vm.config - vm.bar));
	cfg_write(w + 12, 4, 4);
	CHECK(cfg_read(w + 16, 4) == CID);
	cfg_write(w + 8, 4, (uint32_t)(vm.common - vm.bar) + VIRTIO_PCI_COMMON_STATUS);
	cfg_write(w + 12, 4, 1);
	cfg_write(w + 16, 1, 1);
	CHECK(vio_read(VIRTIO_PCI_COMMON_STATUS, 1) == 1);
	CHECK(cfg_read(w + 16, 1) == 1);
	cfg_write(w + 16, 1, 0);
	CHECK(vio_read(VIRTIO_PCI_COMMON_STATUS, 1) == 0);
	cfg_write(w + 8, 4, 0xfffffffc);
	cfg_write(w + 12, 4, 4);
	CHECK(cfg_read(w + 16, 4) == 0xffffffff);
	cfg_write(w + 12, 4, 3);
	cfg_write(w + 16, 4, 1);
	cfg_write(w + 12, 4, 0);
}

static void
test_frame(void)
{
	unsigned long before = interrupts(5), all = 0;

	CHECK(mmio_read(FRAME + 0x008, 4) == (1u << 31 | (BASE_SPI + 32) << 16 | SPIS));
	CHECK(mmio_read(FRAME + 0xfcc, 4) != 0);
	mmio_write(FRAME + 0x040, 4, FIRST_INTID + 5);
	mmio_write(FRAME + 0x040, 2, FIRST_INTID + 5);
	CHECK(interrupts(5) == before + 2);
	for (size_t i = 0; i < nitems(vm.by_intid); i++)
		all += STAT(vm.by_intid[i]);
	mmio_write(FRAME + 0x040, 4, FIRST_INTID - 1);
	mmio_write(FRAME + 0x040, 4, FIRST_INTID + SPIS);
	mmio_write(FRAME + 0x048, 4, FIRST_INTID + 5);
	mmio_write(FRAME + 0x1040, 4, FIRST_INTID + 5);
	for (size_t i = 0; i < nitems(vm.by_intid); i++)
		all -= STAT(vm.by_intid[i]);
	CHECK(all == 0);
}

/* One message to the guest, which causes one interrupt for the RX queue. */
static void
provoke(void)
{
	driver_send(5, 1, 2, "");
	driver_receive(3, NULL);
	msleep(30);
}

static void
test_msix(void)
{
	unsigned long rx_irqs, tx_irqs;
	int flags = vm.cap_msix + PCI_MSIX_FLAGS;

	if (!vm.cap_msix)
		return;
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 0);
	vm_irq_mode(&vm, IRQ_MSIX);
	driver_up();
	rx_irqs = interrupts(17);
	tx_irqs = interrupts(18);
	provoke();
	CHECK(interrupts(17) > rx_irqs && interrupts(18) > tx_irqs);
	CHECK(interrupts(16) == 0 && interrupts(19) == 0);

	for (int all = 0; all < 2; all++) {
		if (all)
			cfg_write(flags, 2, PCI_MSIX_FLAGS_ENABLE | PCI_MSIX_FLAGS_MASKALL);
		else
			mmio_write(vm.table + 16 + PCI_MSIX_ENTRY_VECTOR_CTRL, 4, 1);
		rx_irqs = interrupts(17);
		provoke();
		CHECK(interrupts(17) == rx_irqs);
		CHECK(mmio_read(vm.pending, 8) & 2);
		if (all)
			cfg_write(flags, 2, PCI_MSIX_FLAGS_ENABLE);
		else
			mmio_write(vm.table + 16 + PCI_MSIX_ENTRY_VECTOR_CTRL, 4, 0);
		CHECK(interrupts(17) == rx_irqs + 1);
		CHECK(mmio_read(vm.pending, 8) == 0);
	}
	/* Switched off and on again. */
	cfg_write(flags, 2, 0);
	rx_irqs = interrupts(17);
	tx_irqs = interrupts(18);
	provoke();
	CHECK(interrupts(17) == rx_irqs && interrupts(18) == tx_irqs);
	cfg_write(flags, 2, PCI_MSIX_FLAGS_ENABLE);
	CHECK(interrupts(17) == rx_irqs + 1 && interrupts(18) == tx_irqs + 1);
	/* A queue without a vector is silent. */
	vio_write(VIRTIO_PCI_COMMON_Q_SELECT, 2, 0);
	vio_write(VIRTIO_PCI_COMMON_Q_MSIX, 2, VIRTIO_MSI_NO_VECTOR);
	rx_irqs = interrupts(17);
	provoke();
	CHECK(interrupts(17) == rx_irqs);
	/* The table goes back as it was written. */
	CHECK(mmio_read(vm.table + 32, 8) == FRAME + 0x40 && mmio_read(vm.table + 40, 8) == FIRST_INTID + 18);
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 0);
	cfg_write(flags, 2, 0);
}

static void
test_msi(void)
{
	int flags = vm.cap_msi + PCI_MSI_FLAGS;
	unsigned long before, was[3];
	uint32_t on;

	if (!vm.cap_msi)
		return;
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 0);
	vm_irq_mode(&vm, IRQ_MSI);
	driver_up();
	mmio_read(vm.isr, 1);
	before = interrupts(8);
	provoke();
	CHECK(interrupts(8) > before);
	CHECK(mmio_read(vm.isr, 1) == 1 && mmio_read(vm.isr, 1) == 0);

	on = cfg_read(flags, 2);
	if ((on >> 1 & 7) == 2) {
		CHECK(interrupts(9) == 0);
		for (uint32_t q = 0; q < 2; q++) {
			vio_write(VIRTIO_PCI_COMMON_Q_SELECT, 2, q);
			vio_write(VIRTIO_PCI_COMMON_Q_MSIX, 2, q + 1);
		}
		before = interrupts(8);
		provoke();
		CHECK(interrupts(8) == before && interrupts(9) > 0 && interrupts(10) > 0);
	}
	/* What comes while MSI is off is announced once it is on. */
	cfg_write(flags, 2, on & ~1u);
	mmio_read(vm.isr, 1);
	for (uint32_t i = 0; i < 3; i++)
		was[i] = interrupts(8 + i);
	provoke();
	for (uint32_t i = 0; i < 3; i++)
		CHECK(interrupts(8 + i) == was[i]);
	cfg_write(flags, 2, on);
	for (uint32_t i = 0; i < 3; i++)
		CHECK(interrupts(8 + i) == was[i] + ((on >> 1 & 7) == 2 ? i > 0 : i == 0));
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 0);
	cfg_write(flags, 2, 0);
}

static void
test_line(void)
{
	int flags = vm.cap_msix + PCI_MSIX_FLAGS, own = LINE_BASE + vm_slot;
	unsigned long before;

	if (getenv("TEST_LINE") == NULL)
		return;
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 0);
	vm_irq_mode(&vm, IRQ_LINE);
	driver_up();
	mmio_read(vm.isr, 1);
	before = STAT(vm.by_intid[own]);
	CHECK(!STAT(vm.lines[vm_slot - 1]) && !(cfg_read(PCI_STATUS, 2) & PCI_STATUS_INTERRUPT));
	provoke();
	CHECK(STAT(vm.lines[vm_slot - 1]) && STAT(vm.by_intid[own]) == before + 1 && cfg_read(PCI_STATUS, 2) & PCI_STATUS_INTERRUPT);
	/* The driver may hold the line down. */
	cfg_write(PCI_COMMAND, 2, PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER | PCI_COMMAND_INTX_DISABLE);
	CHECK(!STAT(vm.lines[vm_slot - 1]) && cfg_read(PCI_STATUS, 2) & PCI_STATUS_INTERRUPT);
	cfg_write(PCI_COMMAND, 2, PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
	CHECK(STAT(vm.lines[vm_slot - 1]));
	CHECK(mmio_read(vm.isr, 1) == 1 && !STAT(vm.lines[vm_slot - 1]) && mmio_read(vm.isr, 1) == 0);
	/* Messages take the line's place. */
	if (vm.cap_msix) {
		provoke();
		CHECK(STAT(vm.lines[vm_slot - 1]));
		cfg_write(flags, 2, PCI_MSIX_FLAGS_ENABLE);
		CHECK(!STAT(vm.lines[vm_slot - 1]));
		provoke();
		CHECK(!STAT(vm.lines[vm_slot - 1]));
		cfg_write(flags, 2, 0);
		CHECK(STAT(vm.lines[vm_slot - 1]));
	}
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 0);
	CHECK(!STAT(vm.lines[vm_slot - 1]));
}

static void
test_exchange(void)
{
	for (int round = 0; round < 6; round++) {
		if (round < 4)
			vm_irq_mode(&vm, round % 2 && vm.cap_msi ? IRQ_MSI : vm.cap_msix ? IRQ_MSIX : IRQ_MSI);
		driver_up();
		both_ways();
		vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 0);
	}
}

static bool stop;

static uint64_t
next(uint64_t *x)
{
	*x ^= *x << 13; *x ^= *x >> 7; *x ^= *x << 17;
	return (*x * 0x2545f4914f6cdd1dull >> 7);
}

static uint64_t
garbage_value(uint64_t *x)
{
	uint64_t r = next(x);

	switch (r >> 60 & 7) {
	case 0: return (RAM_BASE + (next(x) % (RAM_SIZE + 64) & ~15ull));
	case 1: return (next(x) & 15);
	case 2: return (1ull << (next(x) & 63));
	case 3: return (~0ull);
	default: return (next(x));
	}
}

static void *
garbage(void *arg)
{
	uint64_t x = (uintptr_t)arg * 0x9e3779b97f4a7c15ull + 1;
	unsigned long n = 0;

	while (!STAT(stop)) {
		uint64_t r = next(&x), v = garbage_value(&x), pa;
		unsigned size = 1u << (r & 3);

		switch (r >> 2 & 15) {
		case 0: pa = next(&x); break;
		case 1: pa = ECAM + next(&x) % 0x10000000; break;
		case 2: pa = MEM + next(&x) % MEM_SIZE; break;
		case 3: pa = FRAME + (next(&x) & 0xffff); break;
		case 4: case 5: pa = DEVICE + (next(&x) & 0xff); break;
		case 6: pa = vm.bar + (next(&x) & 0x7fff); break;
		case 7: pa = vm.table + (next(&x) & 63); break;
		case 8: pa = vm.notify + (next(&x) & 15); break;
		default: pa = vm.common + (next(&x) & 63); break;
		}
		if ((r >> 8 & 7) != 0)
			pa &= ~(uint64_t)(size - 1);
		if ((r >> 12 & 255) == 0)
			size = (unsigned)next(&x);
		if ((r >> 20 & 63) == 0) {
			mmio_write(DEVICE + PCI_BASE_ADDRESS_0, 4, vm.bar);
			mmio_write(DEVICE + PCI_COMMAND, 2, 6);
		}
		(void)pci_access(pa, size, r >> 11 & 1, &v);
		n++;
	}
	return ((void *)n);
}

/* A driver that gets far enough for the thread to look at rings full of rubbish. */
static void *
rubbish_rings(void *arg)
{
	uint64_t x = (uintptr_t)arg, rings = vm_alloc(3 * 16384);
	unsigned long n = 0;

	while (!STAT(stop)) {
		uint16_t avail = 1 + (uint16_t)(next(&x) & 7);

		vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 0);
		vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 11);
		for (uint32_t q = 0; q < 3; q++) {
			uint64_t at = rings + q * 16384;
			struct virtio_desc *d = (void *)(vm_ram + at);

			for (int i = 0; i < 256; i++) {
				uint64_t r = next(&x);

				d[i] = (struct virtio_desc) {
					(r & 63) ? RAM_BASE + next(&x) % RAM_SIZE : garbage_value(&x),
					(r >> 6 & 63) ? 44 + (uint32_t)(next(&x) % 5000) : (uint32_t)next(&x),
					(uint16_t)((r >> 12 & 7) | (q == 0 ? 2 : 0)) & ((r >> 15 & 15) ? 3 : 7),
					(uint16_t)((r >> 20 & 63) ? (i + 1) % 256 : next(&x)) };
				((uint16_t *)(void *)(vm_ram + at + 4100))[i] = (uint16_t)((r >> 30 & 63) ? r >> 40 & 255 : r >> 40);
			}
			struct hdr h = { CID, 2, 1 + (next(&x) & 3), HOST_PORT, (uint32_t)next(&x) & 255, 1,
				(uint16_t)(next(&x) & 7), 3, 65536, 0 };
			if (d[0].vd_addr - RAM_BASE < RAM_SIZE - sizeof(h))
				memcpy(vm_ram + d[0].vd_addr - RAM_BASE, &h, sizeof(h));
			__atomic_store_n((uint16_t *)(void *)(vm_ram + at + 4098), avail, __ATOMIC_RELEASE);
			vio_write(VIRTIO_PCI_COMMON_Q_SELECT, 2, q);
			mmio_write(vm.common + VIRTIO_PCI_COMMON_Q_DESCLO, 8, RAM_BASE + at);
			mmio_write(vm.common + VIRTIO_PCI_COMMON_Q_AVAILLO, 8, RAM_BASE + at + 4096);
			mmio_write(vm.common + VIRTIO_PCI_COMMON_Q_USEDLO, 8, RAM_BASE + at + 8192);
			vio_write(VIRTIO_PCI_COMMON_Q_ENABLE, 2, 1);
		}
		vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 15);
		mmio_write(vm.notify + vm.notify_multiplier, 2, 1);
		usleep(200);
		n++;
	}
	/* The rings and buffers are the guest's again once the reset has been answered. */
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 0);
	return ((void *)n);
}

static void
run_garbage(void *(*first)(void *), int others)
{
	pthread_t t[5];
	unsigned long total = 0, rounds;
	void *n;

	__atomic_store_n(&stop, false, __ATOMIC_RELAXED);
	CHECK(pthread_create(&t[0], NULL, first, (void *)99) == 0);
	for (int i = 1; i <= others; i++)
		CHECK(pthread_create(&t[i], NULL, garbage, (void *)(uintptr_t)i) == 0);
	usleep((useconds_t)(garbage_seconds * 1e6));
	__atomic_store_n(&stop, true, __ATOMIC_RELAXED);
	pthread_join(t[0], &n);
	rounds = (unsigned long)n;
	for (int i = 1; i <= others; i++) {
		pthread_join(t[i], &n);
		total += (unsigned long)n;
	}
	printf("  %lu rounds or accesses, %lu more by %d others\n", rounds, total, others);
}

static void
recovered(void)
{
	cfg_write(vm.cap_window + 4, 1, 0);
	vm_enumerate(MEM + 0x200000);
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 0);
	test_exchange();
}

static void
test_garbage(void)
{
	run_garbage(garbage, 3);
	recovered();
}

static void
test_rubbish_rings(void)
{
	int l = unix_socket("00000002.00005678", true);
	char path[100];

	run_garbage(rubbish_rings, 0);
#ifndef __SANITIZE_THREAD__
	/* The device may be given memory that another CPU is writing. */
	run_garbage(rubbish_rings, 2);
#endif
	close(l);
	snprintf(path, sizeof(path), "%s/00000002.00005678", dir);
	unlink(path);
	recovered();
}

#define T(name) { #name, test_##name }
static const struct { const char *name; void (*run)(void); } tests[] = {
	T(bus), T(bar), T(registers), T(window), T(frame), T(msix), T(msi), T(line),
	T(exchange), T(garbage), T(rubbish_rings),
};

int
main(void)
{
	char command[100];
	uint64_t v;

	setvbuf(stdout, NULL, _IOLBF, 0);
	if (getenv("GARBAGE_SECONDS") != NULL)
		garbage_seconds = atof(getenv("GARBAGE_SECONDS"));
	CHECK(!pci_access(ECAM, 4, false, &v));
	CHECK(mkdtemp(dir) != NULL);
	CHECK(vm_start(2, dir) == -1 && vm_start(CID, "a,b") == -1);
	CHECK(vm_start(CID, dir) == 0 && vm_start(CID, dir) == -1);
	vm_enumerate(MEM);
	CHECK((vm.cap_msi != 0) == (getenv("UVM_PCI_MSI") == NULL || atoi(getenv("UVM_PCI_MSI")) > 0));
	CHECK((vm.cap_msix != 0) == (getenv("UVM_PCI_MSIX") == NULL));
	rx = vm_alloc(16 * 4096);
	tx = vm_alloc(4096);
	for (size_t i = 0; i < nitems(tests); i++) {
		double t = now_s();

		printf("%s\n", tests[i].name);
		alarm(300);
		tests[i].run();
		printf("  ok, %.1f s\n", now_s() - t);
	}
	snprintf(command, sizeof(command), "rm -rf %s", dir);
	(void)!system(command);
	printf("pci: all passed\n");
	return (0);
}
