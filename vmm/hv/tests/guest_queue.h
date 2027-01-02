#pragma once
/* The driver's side of a virtqueue, and test data: the same for the test drivers of both virtio transports (testvm.h). */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

struct vm_dev;

struct gseg { uint64_t addr; uint32_t len; bool write; };

struct gvq {
	struct vm_dev *dev;
	int num;
	uint16_t size, max_size;
	uint16_t want;		/* the ring size asked for, 0: the device's */
	uint64_t gpa;
	size_t bytes;
	uint64_t notify;
	uint64_t indirect;	/* tables for it, or 0 (virtio 1.0 only) */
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
