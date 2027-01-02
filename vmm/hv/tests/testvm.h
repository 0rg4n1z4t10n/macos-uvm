#pragma once
/*
 * Just enough of a VM to run a virtio device of this VMM on Linux: guest
 * memory, a PCI device with one interrupt, and the driver's side of a legacy
 * virtio device and its queues.
 */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <xhyve/pci_emul.h>
#include <xhyve/virtio.h>

/* The device that a test is about; on macOS the only one linked into it */
#ifdef __APPLE__
#include <xhyve/support/linker_set.h>
SET_DECLARE(pci_devemu_set, struct pci_devemu);
#define TEST_DEVICE(sym) _Static_assert(1, #sym)
#define DEVICE(sym) (*SET_BEGIN(pci_devemu_set))
#else
#define TEST_DEVICE(sym) extern const void *sym
#define DEVICE(sym) sym
#endif

#ifndef RAM_SIZE
#define RAM_SIZE (96u << 20)
#endif
extern uint8_t *vm_ram;

enum irq_mode { IRQ_INTX, IRQ_MSI, IRQ_MSIX };
/* The name the shared vsock tests use; the legacy transport calls it INTx. */
#define IRQ_LINE IRQ_INTX
/* What a device uses unless a test asks for another mode. */
#define VM_IRQ_DEFAULT IRQ_MSI

struct vm_dev {
	struct pci_devinst pi;
	enum irq_mode irq_mode;
	pthread_mutex_t irq_mtx;
	pthread_cond_t irq_cond;
	bool irq_edge, irq_stop;
	unsigned long irqs, notifies;
};

/* Counters that other threads look at. */
#define STAT_ADD(x, n) (void)__atomic_fetch_add(&(x), n, __ATOMIC_RELAXED)
#define STAT(x) __atomic_load_n(&(x), __ATOMIC_RELAXED)

void vm_irq_mode(struct vm_dev *d, enum irq_mode mode);
struct vm_dev *vm_add_device(const void *devemu, const char *opts);
/* Blocks until the device interrupts; false after vm_irq_shutdown(). */
bool vm_irq_wait(struct vm_dev *d);
void vm_irq_shutdown(struct vm_dev *d, bool stop);
/* Whether this run wires up the INTx line (IRQ_LINE); always on legacy. */
bool vm_has_line(struct vm_dev *d);

uint32_t vio_read(struct vm_dev *d, int off, int size);
void vio_write(struct vm_dev *d, int off, int size, uint32_t v);
/* The driver's steps of the device's life, the same on both transports. */
void vio_reset(struct vm_dev *d);
/* Reset, ACKNOWLEDGE, DRIVER, then the features wanted, which the device must offer. */
void vio_negotiate(struct vm_dev *d, uint64_t wanted);
void vio_driver_ok(struct vm_dev *d);
/* Device-specific config space, from its start. */
uint64_t vio_cfg_read(struct vm_dev *d, int off, int size);
void vio_notify(struct vm_dev *d, unsigned queue);
/* Misbehaviour toward the device: while it runs, and after a reset. */
void vio_misuse_running(struct vm_dev *d);
void vio_misuse_reset(struct vm_dev *d);

/* Guest memory for good, page aligned. */
uint64_t vm_alloc(size_t size);

struct gseg { uint64_t addr; uint32_t len; bool write; };

struct gvq {
	struct vm_dev *dev;
	int num;
	uint16_t size, max_size;
	uint16_t want;		/* the ring size asked for, 0: the device's */
	uint64_t gpa;
	size_t bytes;
	uint64_t notify;
	uint64_t indirect;	/* tables for it, or 0 */
	volatile struct virtio_desc *desc;
	volatile struct vring_avail *avail;
	volatile struct vring_used *used;
	uint16_t free_head, nr_free, last_used, avail_idx;
	void **token;
};

void gvq_setup(struct gvq *q, struct vm_dev *d, int num);
bool gvq_add(struct gvq *q, const struct gseg *seg, int n, void *token);
void gvq_kick(struct gvq *q);
void *gvq_get(struct gvq *q, uint32_t *len);
void gvq_intr(struct gvq *q, bool on);
bool gvq_pending(struct gvq *q);

#include "check.h"

void msleep(int ms);
/* Position-dependent test data. */
void pattern(uint32_t seed, uint64_t off, void *buf, size_t len);
bool pattern_ok(uint32_t seed, uint64_t off, const void *buf, size_t len);
