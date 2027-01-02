#pragma once
/*
 * Just enough of a VM to run the device on Linux: guest memory, an interrupt
 * controller, and a driver's way through ECAM, the capabilities and the
 * registers of a modern virtio device.  Offsets come from Linux's headers, not
 * from the library's.
 */
#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <linux/pci_regs.h>
#include <linux/virtio_pci.h>
#include <check.h>
#include "../pci.h"
#undef VIRTIO_MSI_NO_VECTOR
#include <xhyve/virtio.h>

#define RAM_BASE 0x100000000ull
#ifndef RAM_SIZE
#define RAM_SIZE (96u << 20)
#endif
#define ECAM 0x40000000ull
#define MEM 0x50000000ull
#define MEM_SIZE 0x1fff0000ull
#define FRAME 0x1fff0000ull
#define BASE_SPI 0x80
#define SPIS 128
/* The slot and the device ID that the functions below look at. */
extern unsigned vm_slot, vm_device;
#define DEVICE (ECAM + ((uint64_t)vm_slot << 15))
#define FIRST_INTID (BASE_SPI + 32)

/* Offsets of a guest address from RAM_BASE index this. */
extern uint8_t *vm_ram;

enum irq_mode { IRQ_MSI, IRQ_MSIX, IRQ_LINE };
#define LINE_BASE 64
/* What a device uses unless a test asks for another mode. */
#define VM_IRQ_DEFAULT IRQ_MSIX

struct vm_dev {
	enum irq_mode irq_mode;
	pthread_mutex_t irq_mtx;
	pthread_cond_t irq_cond;
	bool irq_edge, irq_stop, lines[16];
	unsigned long irqs, notifies;
	unsigned long by_intid[1024];
	uint8_t cap_msi, cap_msix, cap_window;
	uint64_t bar, common, notify, isr, config;
	uint32_t notify_multiplier, config_len;
	uint64_t table, pending;
	unsigned vectors;
};
extern struct vm_dev vm;

/* Counters that other threads look at. */
#define STAT_ADD(x, n) (void)__atomic_fetch_add(&(x), n, __ATOMIC_RELAXED)
#define STAT(x) __atomic_load_n(&(x), __ATOMIC_RELAXED)

uint64_t mmio_read(uint64_t pa, unsigned size);
void mmio_write(uint64_t pa, unsigned size, uint64_t v);
uint32_t cfg_read(int at, unsigned size);
void cfg_write(int at, unsigned size, uint32_t v);

/* Starts the device, or fails like pci_start(). */
int vm_start(uint32_t cid, const char *dir);
/* Finds the device, sizes and places its BAR, reads the capabilities. */
void vm_enumerate(uint64_t bar);

/* The device argument is always &vm; the functions check it. */
void vm_irq_mode(struct vm_dev *d, enum irq_mode mode);
/* Blocks until the device interrupts; false after vm_irq_shutdown(). */
bool vm_irq_wait(struct vm_dev *d);
void vm_irq_shutdown(struct vm_dev *d, bool stop);
/* Whether this run wires up the interrupt line (IRQ_LINE). */
bool vm_has_line(struct vm_dev *d);

uint32_t vio_read(int off, unsigned size);
void vio_write(int off, unsigned size, uint32_t v);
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

void msleep(int ms);
/* Position-dependent test data. */
void pattern(uint32_t seed, uint64_t off, void *buf, size_t len);
bool pattern_ok(uint32_t seed, uint64_t off, const void *buf, size_t len);
