#include "testvm.h"
#include <pthread.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include <xhyve/firmware/kcboot.h>
#include <xhyve/xhyve.h>

#define GET(x) __atomic_load_n(&(x), __ATOMIC_RELAXED)
#define SET(x, v) __atomic_store_n(&(x), v, __ATOMIC_RELAXED)

uint8_t *vm_ram;
static size_t ram_used = 1 << 20;

#define GUEST_ADDR(a) (a)
#define GUEST_NOTIFY(q) do { STAT_ADD((q)->dev->notifies, 1); vio_write((q)->dev, VTCFG_R_QNOTIFY, 2, (uint32_t)(q)->num); } while (0)
#include "guest_queue.inc"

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

void *
paddr_guest2host(uintptr_t addr, size_t len)
{
	return (addr < RAM_SIZE && len <= RAM_SIZE - addr ? vm_ram + addr : NULL);
}

int fbsdrun_virtio_msix(void) { return (getenv("TEST_MSIX") != NULL); }

uint64_t
vm_alloc(size_t size)
{
	uint64_t gpa = ram_used;

	ram_used += roundup2(size, (size_t)4096);
	CHECK(ram_used <= RAM_SIZE);
	return (gpa);
}

/* PCI */

static struct vm_dev *dev_of(struct pci_devinst *pi) { return ((struct vm_dev *)pi); }

static void
irq_set(struct vm_dev *d, bool on)
{
	pthread_mutex_lock(&d->irq_mtx);
	if (on && !d->irq_edge)
		STAT_ADD(d->irqs, 1);
	d->irq_edge = on;
	pthread_cond_broadcast(&d->irq_cond);
	pthread_mutex_unlock(&d->irq_mtx);
}

int pci_msix_enabled(struct pci_devinst *pi) { return (GET(pi->pi_msix.enabled)); }
int pci_msi_enabled(struct pci_devinst *pi) { return (GET(pi->pi_msi.enabled)); }
void pci_generate_msi(struct pci_devinst *pi, int n) { if (GET(pi->pi_msi.enabled)) irq_set(dev_of(pi), true); }
void pci_generate_msix(struct pci_devinst *pi, int n) { irq_set(dev_of(pi), true); }


void
vm_irq_mode(struct vm_dev *d, enum irq_mode mode)
{
	pthread_mutex_lock(&d->irq_mtx);
	d->irq_mode = mode;
	pthread_mutex_unlock(&d->irq_mtx);
	SET(d->pi.pi_msi.enabled, mode == IRQ_MSI);
	SET(d->pi.pi_msix.enabled, mode == IRQ_MSIX);
}

static bool lintr_permitted(struct pci_devinst *pi) { return (!pci_msi_enabled(pi) && !pci_msix_enabled(pi)); }
void pci_lintr_request(struct pci_devinst *pi) { pi->pi_lintr.pin = 1; }

void
pci_lintr_assert(struct pci_devinst *pi)
{
	if (lintr_permitted(pi))
		irq_set(dev_of(pi), true);
}

void
pci_lintr_deassert(struct pci_devinst *pi)
{
	if (lintr_permitted(pi))
		irq_set(dev_of(pi), false);
}

int
pci_emul_add_msixcap(struct pci_devinst *pi, int n, int bar)
{
	pi->pi_msix.table = calloc((size_t)n, sizeof(struct msix_table_entry));
	pi->pi_msix.table_bar = pi->pi_msix.pba_bar = bar;
	return (0);
}

int pci_emul_add_msicap(struct pci_devinst *pi, int n) { return (0); }
int pci_msix_table_bar(struct pci_devinst *pi) { return (pi->pi_msix.table ? pi->pi_msix.table_bar : -1); }
int pci_msix_pba_bar(struct pci_devinst *pi) { return (pci_msix_table_bar(pi)); }
uint64_t pci_emul_msix_tread(struct pci_devinst *pi, uint64_t o, int s) { return (0); }
int pci_emul_msix_twrite(struct pci_devinst *pi, uint64_t o, int s, uint64_t v) { return (0); }
int pci_emul_alloc_bar(struct pci_devinst *pi, int i, enum pcibar_type t, uint64_t s) { return (0); }

struct vm_dev *
vm_add_device(const void *devemu, const char *opts)
{
	struct vm_dev *d = calloc(1, sizeof(*d));
	char *o = strdup(opts);

	vm_init();
	pthread_mutex_init(&d->irq_mtx, NULL);
	pthread_cond_init(&d->irq_cond, NULL);
	d->pi.pi_d = (struct pci_devemu *)(uintptr_t)devemu;
	if (d->pi.pi_d->pe_init(&d->pi, o) != 0) {
		free(o);
		free(d);
		return (NULL);
	}
	free(o);
	return (d);
}

bool
vm_irq_wait(struct vm_dev *d)
{
	bool stop;

	pthread_mutex_lock(&d->irq_mtx);
	while (!d->irq_edge && !d->irq_stop)
		pthread_cond_wait(&d->irq_cond, &d->irq_mtx);
	stop = d->irq_stop;
	if (d->irq_mode != IRQ_INTX)
		d->irq_edge = false;
	pthread_mutex_unlock(&d->irq_mtx);
	if (stop)
		return (false);
	/* Also lowers the interrupt line. */
	if (d->irq_mode == IRQ_INTX)
		(void)vio_read(d, VTCFG_R_ISR, 1);
	return (true);
}

void
vm_irq_shutdown(struct vm_dev *d, bool stop)
{
	pthread_mutex_lock(&d->irq_mtx);
	d->irq_stop = stop;
	if (stop)
		d->irq_edge = false;
	pthread_cond_broadcast(&d->irq_cond);
	pthread_mutex_unlock(&d->irq_mtx);
}

uint32_t
vio_read(struct vm_dev *d, int off, int size)
{
	return ((uint32_t)d->pi.pi_d->pe_barread(0, &d->pi, 0, (uint64_t)off, size));
}

void
vio_write(struct vm_dev *d, int off, int size, uint32_t v)
{
	d->pi.pi_d->pe_barwrite(0, &d->pi, 0, (uint64_t)off, size, v);
}

bool vm_has_line(struct vm_dev *d) { (void)d; return (true); }

void
vio_reset(struct vm_dev *d)
{
	vio_write(d, VTCFG_R_STATUS, 1, 0);
}

/* Legacy virtio has no FEATURES_OK step, and no feature above the 32 bits. */
void
vio_negotiate(struct vm_dev *d, uint64_t wanted)
{
	vio_reset(d);
	vio_write(d, VTCFG_R_STATUS, 1, VTCFG_STATUS_ACK);
	vio_write(d, VTCFG_R_STATUS, 1, VTCFG_STATUS_ACK | VTCFG_STATUS_DRIVER);
	CHECK((wanted & ~(uint64_t)vio_read(d, VTCFG_R_HOSTCAP, 4)) == 0);
	vio_write(d, VTCFG_R_GUESTCAP, 4, (uint32_t)wanted);
}

void
vio_driver_ok(struct vm_dev *d)
{
	vio_write(d, VTCFG_R_STATUS, 1, VTCFG_STATUS_ACK |
		  VTCFG_STATUS_DRIVER | VTCFG_STATUS_DRIVER_OK);
}

uint64_t
vio_cfg_read(struct vm_dev *d, int off, int size)
{
	/* The config space moves when MSI-X is on. */
	int base = d->pi.pi_msix.table != NULL ? VTCFG_R_CFG1 : VTCFG_R_CFG0;

	return (vio_read(d, base + off, size));
}

void
vio_notify(struct vm_dev *d, unsigned queue)
{
	vio_write(d, VTCFG_R_QNOTIFY, 2, queue);
}

void
vio_misuse_running(struct vm_dev *d)
{
	vio_notify(d, 77);
	vio_write(d, VTCFG_R_QSEL, 2, 9);
	vio_write(d, VTCFG_R_PFN, 4, 5);
}

void
vio_misuse_reset(struct vm_dev *d)
{
	vio_write(d, VTCFG_R_STATUS, 1, 7);
	vio_write(d, VTCFG_R_QSEL, 2, 0);
	vio_write(d, VTCFG_R_PFN, 4, 0xfffffff0);
	vio_write(d, VTCFG_R_PFN, 4, 0);
	vio_notify(d, 0);
}

/* Queues, as a driver sees them */

void
gvq_setup(struct gvq *q, struct vm_dev *d, int num)
{
	vio_write(d, VTCFG_R_QSEL, 2, (uint32_t)num);
	/* Legacy virtio lets the device alone choose the ring size. */
	CHECK(q->want == 0);
	if (q->gpa == 0) {
		q->size = (uint16_t)vio_read(d, VTCFG_R_QNUM, 2);
		CHECK(q->size != 0 && powerof2(q->size));
		q->bytes = vring_size(q->size);
		q->gpa = vm_alloc(q->bytes);
		q->token = calloc(q->size, sizeof(void *));
	}
	q->dev = d;
	q->num = num;
	memset(vm_ram + q->gpa, 0, q->bytes);
	q->desc = (void *)(vm_ram + q->gpa);
	q->avail = (void *)(vm_ram + q->gpa + 16u * q->size);
	q->used = (void *)(vm_ram + roundup2(q->gpa + 16u * q->size + 2u * (3u + q->size), 4096u));
	for (int i = 0; i < q->size; i++)
		q->desc[i].vd_next = (uint16_t)(i + 1);
	q->free_head = 0;
	q->nr_free = q->size;
	q->last_used = q->avail_idx = 0;
	vio_write(d, VTCFG_R_PFN, 4, (uint32_t)(q->gpa >> VRING_PFN));
	CHECK(vio_read(d, VTCFG_R_PFN, 4) == q->gpa >> VRING_PFN);
	if (d->irq_mode == IRQ_MSIX)
		vio_write(d, VTCFG_R_QVEC, 2, (uint32_t)num);
}


void kcboot_guest_called(void)
{
}
