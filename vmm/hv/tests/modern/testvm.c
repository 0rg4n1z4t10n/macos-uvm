#include "testvm.h"
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#define GVQ_TABLE 208

uint8_t *vm_ram;
unsigned vm_slot = 1, vm_device = 0x1053;
struct vm_dev vm = { .irq_mtx = PTHREAD_MUTEX_INITIALIZER, .irq_cond = PTHREAD_COND_INITIALIZER };
static size_t ram_used = 1 << 20;

#define GUEST_ADDR(a) (RAM_BASE + (a))
#define GUEST_NOTIFY(q) do { STAT_ADD(vm.notifies, 1); mmio_write((q)->notify, 2, (uint64_t)(q)->num); } while (0)
#include "../guest_queue.inc"

static void
vm_init(void)
{
	if (vm_ram != NULL)
		return;
	/* Nothing is mapped right after it. */
	vm_ram = mmap(NULL, RAM_SIZE + 65536, PROT_NONE,
		      MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	CHECK(vm_ram != MAP_FAILED);
	CHECK(mprotect(vm_ram, RAM_SIZE, PROT_READ | PROT_WRITE) == 0);
	pattern_init();
}

/* Wraps for lengths beyond RAM_SIZE, as the monitor's ram_at() does. */
static void *
ram(void *ctx, uint64_t pa, uint64_t len)
{
	CHECK(ctx == &vm);
	if (pa < RAM_BASE || pa - RAM_BASE > RAM_SIZE - len)
		return (NULL);
	return (vm_ram + (pa - RAM_BASE));
}

uint64_t
vm_alloc(size_t size)
{
	uint64_t gpa = ram_used;

	ram_used += (size + 4095) & ~(size_t)4095;
	CHECK(ram_used <= RAM_SIZE);
	return (gpa);
}

/* Accesses */

uint64_t
mmio_read(uint64_t pa, unsigned size)
{
	uint64_t v = 0x5555555555555555;

	CHECK(pci_access(pa, size, false, &v));
	CHECK(size == 8 || v >> size * 8 == 0);
	return (v);
}

void
mmio_write(uint64_t pa, unsigned size, uint64_t v)
{
	CHECK(pci_access(pa, size, true, &v));
}

uint32_t cfg_read(int at, unsigned size) { return ((uint32_t)mmio_read(DEVICE + (uint64_t)at, size)); }
void cfg_write(int at, unsigned size, uint32_t v) { mmio_write(DEVICE + (uint64_t)at, size, v); }
uint32_t vio_read(int off, unsigned size) { return ((uint32_t)mmio_read(vm.common + (uint64_t)off, size)); }
void vio_write(int off, unsigned size, uint32_t v) { mmio_write(vm.common + (uint64_t)off, size, v); }

void
vio_notify(struct vm_dev *d, unsigned queue)
{
	CHECK(d == &vm);
	vio_write(VIRTIO_PCI_COMMON_Q_SELECT, 2, queue);
	mmio_write(vm.notify + vio_read(VIRTIO_PCI_COMMON_Q_NOFF, 2) *
		   vm.notify_multiplier, 2, queue);
}

void
vio_misuse_running(struct vm_dev *d)
{
	/* Nothing is poked while the device runs: the legacy side does. */
	CHECK(d == &vm);
}

void
vio_misuse_reset(struct vm_dev *d)
{
	CHECK(d == &vm);
	for (unsigned q = 0; q < 4; q++)
		vio_notify(d, q);
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 15);
	for (unsigned q = 0; q < 4; q++)
		vio_notify(d, q);
}

/* Interrupts */

static void
interrupt(void *ctx, uint32_t intid)
{
	CHECK(ctx == &vm);
	CHECK(intid >= FIRST_INTID && intid < FIRST_INTID + SPIS);
	STAT_ADD(vm.by_intid[intid], 1);
	pthread_mutex_lock(&vm.irq_mtx);
	if (!vm.irq_edge)
		STAT_ADD(vm.irqs, 1);
	vm.irq_edge = true;
	pthread_cond_broadcast(&vm.irq_cond);
	pthread_mutex_unlock(&vm.irq_mtx);
}

static void
line(void *ctx, uint32_t intid, bool up)
{
	CHECK(ctx == &vm && intid > LINE_BASE && intid <= LINE_BASE + 16);
	pthread_mutex_lock(&vm.irq_mtx);
	CHECK(vm.lines[intid - 1 - LINE_BASE] != up);
	__atomic_store_n(&vm.lines[intid - 1 - LINE_BASE], up, __ATOMIC_RELAXED);
	if (up)
		STAT_ADD(vm.by_intid[intid], 1);
	if (up && intid == LINE_BASE + vm_slot)
		STAT_ADD(vm.irqs, 1);
	pthread_cond_broadcast(&vm.irq_cond);
	pthread_mutex_unlock(&vm.irq_mtx);
}

bool
vm_has_line(struct vm_dev *d)
{
	CHECK(d == &vm);
	return (getenv("TEST_LINE") != NULL);
}

void
vm_irq_mode(struct vm_dev *d, enum irq_mode mode)
{
	uint64_t doorbell = FRAME + 0x40;

	CHECK(d == &vm);
	pthread_mutex_lock(&vm.irq_mtx);
	vm.irq_mode = mode;
	pthread_mutex_unlock(&vm.irq_mtx);
	if (vm.cap_msix)
		cfg_write(vm.cap_msix + PCI_MSIX_FLAGS, 2, 0);
	if (vm.cap_msi)
		cfg_write(vm.cap_msi + PCI_MSI_FLAGS, 2, 0);
	if (mode == IRQ_LINE) {
		CHECK(cfg_read(PCI_INTERRUPT_PIN, 1) == 1);
		return;
	}
	if (mode == IRQ_MSI) {
		int messages = (int)cfg_read(vm.cap_msi + PCI_MSI_FLAGS, 2) >> 1 & 7;

		CHECK(vm.cap_msi != 0);
		CHECK(cfg_read(vm.cap_msi + PCI_MSI_FLAGS, 2) & PCI_MSI_FLAGS_64BIT);
		cfg_write(vm.cap_msi + PCI_MSI_ADDRESS_LO, 4, (uint32_t)doorbell);
		cfg_write(vm.cap_msi + PCI_MSI_ADDRESS_HI, 4, (uint32_t)(doorbell >> 32));
		cfg_write(vm.cap_msi + PCI_MSI_DATA_64, 2, FIRST_INTID + 8);
		cfg_write(vm.cap_msi + PCI_MSI_FLAGS, 2, (uint32_t)(messages << 4 | 1));
		return;
	}
	CHECK(vm.cap_msix != 0);
	cfg_write(vm.cap_msix + PCI_MSIX_FLAGS, 2, PCI_MSIX_FLAGS_ENABLE | PCI_MSIX_FLAGS_MASKALL);
	for (unsigned i = 0; i < vm.vectors; i++) {
		mmio_write(vm.table + i * 16, 4, (uint32_t)doorbell);
		mmio_write(vm.table + i * 16 + 4, 4, doorbell >> 32);
		mmio_write(vm.table + i * 16 + 8, 4, FIRST_INTID + 16 + i);
		mmio_write(vm.table + i * 16 + 12, 4, 0);
	}
	cfg_write(vm.cap_msix + PCI_MSIX_FLAGS, 2, PCI_MSIX_FLAGS_ENABLE);
}

bool
vm_irq_wait(struct vm_dev *d)
{
	bool stop;

	CHECK(d == &vm);
	for (;;) {
		pthread_mutex_lock(&vm.irq_mtx);
		while (!(vm.irq_mode == IRQ_LINE ? vm.lines[vm_slot - 1] : vm.irq_edge) && !vm.irq_stop)
			pthread_cond_wait(&vm.irq_cond, &vm.irq_mtx);
		stop = vm.irq_stop;
		vm.irq_edge = false;
		pthread_mutex_unlock(&vm.irq_mtx);
		if (stop)
			return (false);
		/* A driver without MSI-X goes by the ISR register alone. */
		if (vm.irq_mode == IRQ_MSIX || (mmio_read(vm.isr, 1) & 1))
			return (true);
	}
}

void
vm_irq_shutdown(struct vm_dev *d, bool stop)
{
	CHECK(d == &vm);
	pthread_mutex_lock(&vm.irq_mtx);
	vm.irq_stop = stop;
	if (stop)
		vm.irq_edge = false;
	pthread_cond_broadcast(&vm.irq_cond);
	pthread_mutex_unlock(&vm.irq_mtx);
}

/* Discovery */

int
vm_start(uint32_t cid, const char *dir)
{
	pci_config c = { .ecam = ECAM, .ecam_size = 0x10000000, .mem = MEM,
		.mem_size = MEM_SIZE, .msi_frame = FRAME,
		.msi_base_spi = BASE_SPI, .msi_spis = SPIS, .ram = ram,
		.interrupt = interrupt, .ctx = &vm,
		.line = getenv("TEST_LINE") ? line : NULL, .line_base = LINE_BASE };

	vm_init();
	return (pci_start(&c, cid, dir));
}

void
vm_enumerate(uint64_t bar)
{
	uint32_t size, last = 0x3f;
	int at;

	CHECK(cfg_read(PCI_VENDOR_ID, 4) == (vm_device << 16 | 0x1af4));
	CHECK(cfg_read(PCI_REVISION_ID, 1) >= 1);
	CHECK((cfg_read(PCI_HEADER_TYPE, 1) & 0xff) == 0);
	CHECK(cfg_read(PCI_INTERRUPT_PIN, 1) == (getenv("TEST_LINE") != NULL));
	CHECK(cfg_read(PCI_SUBSYSTEM_ID, 2) >= 0x40);
	CHECK(cfg_read(PCI_STATUS, 2) & PCI_STATUS_CAP_LIST);

	cfg_write(PCI_COMMAND, 2, 0);
	cfg_write(PCI_BASE_ADDRESS_0, 4, 0xffffffff);
	size = cfg_read(PCI_BASE_ADDRESS_0, 4);
	CHECK((size & 15) == 0);
	size = ~size + 1;
	CHECK(size >= 4096 && (size & (size - 1)) == 0 && bar % size == 0);
	for (at = PCI_BASE_ADDRESS_1; at <= PCI_BASE_ADDRESS_5; at += 4) {
		cfg_write(at, 4, 0xffffffff);
		CHECK(cfg_read(at, 4) == 0);
	}
	cfg_write(PCI_ROM_ADDRESS, 4, 0xffffffff);
	CHECK(cfg_read(PCI_ROM_ADDRESS, 4) == 0);
	cfg_write(PCI_BASE_ADDRESS_0, 4, (uint32_t)bar);
	CHECK(cfg_read(PCI_BASE_ADDRESS_0, 4) == bar);
	cfg_write(PCI_COMMAND, 2, PCI_COMMAND_MEMORY | PCI_COMMAND_MASTER);
	vm.bar = bar;

	vm.cap_msi = vm.cap_msix = 0;
	for (at = (int)cfg_read(PCI_CAPABILITY_LIST, 1); at != 0; at = (int)cfg_read(at + 1, 1)) {
		uint32_t offset = cfg_read(at + 8, 4), length = cfg_read(at + 12, 4);

		CHECK((at & 3) == 0 && (uint32_t)at > last);
		last = (uint32_t)at;
		switch (cfg_read(at, 1)) {
		case PCI_CAP_ID_MSI:
			vm.cap_msi = (uint8_t)at;
			last += 13;
			break;
		case PCI_CAP_ID_MSIX:
			vm.cap_msix = (uint8_t)at;
			vm.vectors = (cfg_read(at + PCI_MSIX_FLAGS, 2) & PCI_MSIX_FLAGS_QSIZE) + 1;
			CHECK((cfg_read(at + PCI_MSIX_TABLE, 4) & 7) == 0);
			vm.table = bar + cfg_read(at + PCI_MSIX_TABLE, 4);
			vm.pending = bar + cfg_read(at + PCI_MSIX_PBA, 4);
			CHECK(vm.table + vm.vectors * 16 <= bar + size && vm.pending + 8 <= bar + size);
			last += 11;
			break;
		case PCI_CAP_ID_VNDR:
			CHECK(cfg_read(at + 2, 1) >= 16 && cfg_read(at + 4, 1) == 0);
			last += cfg_read(at + 2, 1) - 1;
			CHECK(cfg_read(at + 3, 1) == VIRTIO_PCI_CAP_PCI_CFG || (uint64_t)offset + length <= size);
			switch (cfg_read(at + 3, 1)) {
			case VIRTIO_PCI_CAP_COMMON_CFG:
				vm.common = bar + offset;
				CHECK(length >= VIRTIO_PCI_COMMON_Q_USEDHI + 4 && offset % 4 == 0);
				break;
			case VIRTIO_PCI_CAP_NOTIFY_CFG:
				CHECK(cfg_read(at + 2, 1) >= 20 && offset % 2 == 0);
				vm.notify = bar + offset;
				vm.notify_multiplier = cfg_read(at + 16, 4);
				CHECK(vm.notify_multiplier * 2 + 2 <= length);
				break;
			case VIRTIO_PCI_CAP_ISR_CFG:
				vm.isr = bar + offset;
				CHECK(length >= 1);
				break;
			case VIRTIO_PCI_CAP_DEVICE_CFG:
				vm.config = bar + offset;
				vm.config_len = length;
				CHECK(length >= 8 && offset % 4 == 0);
				break;
			case VIRTIO_PCI_CAP_PCI_CFG:
				vm.cap_window = (uint8_t)at;
				CHECK(cfg_read(at + 2, 1) >= 20);
				break;
			default:
				CHECK(!"unknown virtio capability");
			}
			break;
		default:
			CHECK(!"unknown capability");
		}
	}
	CHECK(last < 256);
	CHECK(vm.common && vm.notify && vm.isr && vm.config && vm.cap_window);
}

void
vio_reset(struct vm_dev *d)
{
	CHECK(d == &vm);
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 0);
	CHECK(vio_read(VIRTIO_PCI_COMMON_STATUS, 1) == 0);
}

uint64_t
vio_cfg_read(struct vm_dev *d, int off, int size)
{
	CHECK(d == &vm);
	return (mmio_read(vm.config + (uint64_t)off, size));
}

void
vio_negotiate(struct vm_dev *d, uint64_t wanted)
{
	uint64_t offered;

	CHECK(d == &vm);
	vio_reset(d);
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 1);
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 3);
	vio_write(VIRTIO_PCI_COMMON_DFSELECT, 4, 0);
	offered = vio_read(VIRTIO_PCI_COMMON_DF, 4);
	vio_write(VIRTIO_PCI_COMMON_DFSELECT, 4, 1);
	offered |= (uint64_t)vio_read(VIRTIO_PCI_COMMON_DF, 4) << 32;
	CHECK(offered >> 32 & 1);
	CHECK((wanted & ~offered) == 0);
	wanted |= 1ull << 32;
	vio_write(VIRTIO_PCI_COMMON_GFSELECT, 4, 0);
	vio_write(VIRTIO_PCI_COMMON_GF, 4, (uint32_t)wanted);
	vio_write(VIRTIO_PCI_COMMON_GFSELECT, 4, 1);
	vio_write(VIRTIO_PCI_COMMON_GF, 4, (uint32_t)(wanted >> 32));
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 11);
	CHECK(vio_read(VIRTIO_PCI_COMMON_STATUS, 1) == 11);
}

void
vio_driver_ok(struct vm_dev *d)
{
	CHECK(d == &vm);
	vio_write(VIRTIO_PCI_COMMON_STATUS, 1, 15);
}

/* Queues, as a driver sees them */

void
gvq_setup(struct gvq *q, struct vm_dev *d, int num)
{
	uint16_t max, size;
	uint64_t desc, avail, used;

	CHECK(d == &vm);
	vio_write(VIRTIO_PCI_COMMON_Q_SELECT, 2, (uint32_t)num);
	max = (uint16_t)vio_read(VIRTIO_PCI_COMMON_Q_SIZE, 2);
	CHECK(max != 0 && (max & (max - 1)) == 0);
	CHECK(vio_read(VIRTIO_PCI_COMMON_Q_ENABLE, 2) == 0);
	size = q->want != 0 ? min(q->want, max) : max;
	q->dev = d;
	vio_write(VIRTIO_PCI_COMMON_Q_SIZE, 2, size);
	CHECK(vio_read(VIRTIO_PCI_COMMON_Q_SIZE, 2) == size);
	q->size = size;
	if (q->gpa == 0) {
		q->max_size = max;
		q->bytes = 16u * max + 4096 + 2u * (3u + max) + 4096 + 6 + 8u * max;
		q->gpa = vm_alloc(q->bytes);
		q->token = calloc(max, sizeof(void *));
	}
	CHECK(max == q->max_size);
	q->num = num;
	memset(q->token, 0, max * sizeof(void *));
	memset(vm_ram + q->gpa, 0, q->bytes);
	/* The three parts are apart, and aligned no better than they must be. */
	desc = q->gpa + 16;
	avail = desc + 16u * q->size + 2;
	used = ((avail + 2u * (3u + q->size) + 3) & ~3ull) + 4;
	q->desc = (void *)(vm_ram + desc);
	q->avail = (void *)(vm_ram + avail);
	q->used = (void *)(vm_ram + used);
	for (int i = 0; i < q->size; i++)
		q->desc[i].vd_next = (uint16_t)(i + 1);
	q->free_head = 0;
	q->nr_free = q->size;
	q->last_used = q->avail_idx = 0;
	if (vm.irq_mode == IRQ_MSIX) {
		vio_write(VIRTIO_PCI_COMMON_Q_MSIX, 2, (uint32_t)num + 1);
		CHECK(vio_read(VIRTIO_PCI_COMMON_Q_MSIX, 2) == (uint32_t)num + 1);
	}
	vio_write(VIRTIO_PCI_COMMON_Q_DESCLO, 4, (uint32_t)(RAM_BASE + desc));
	vio_write(VIRTIO_PCI_COMMON_Q_DESCHI, 4, (uint32_t)((RAM_BASE + desc) >> 32));
	vio_write(VIRTIO_PCI_COMMON_Q_AVAILLO, 4, (uint32_t)(RAM_BASE + avail));
	vio_write(VIRTIO_PCI_COMMON_Q_AVAILHI, 4, (uint32_t)((RAM_BASE + avail) >> 32));
	mmio_write(vm.common + VIRTIO_PCI_COMMON_Q_USEDLO, 8, RAM_BASE + used);
	q->notify = vm.notify + vio_read(VIRTIO_PCI_COMMON_Q_NOFF, 2) * vm.notify_multiplier;
	vio_write(VIRTIO_PCI_COMMON_Q_ENABLE, 2, 1);
	CHECK(vio_read(VIRTIO_PCI_COMMON_Q_ENABLE, 2) == 1);
}
