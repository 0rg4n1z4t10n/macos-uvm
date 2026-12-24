/*-
 * Copyright (c) 2013  Chris Torek <torek @ torek net>
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 *
 * $FreeBSD$
 */

/* xhyve's virtio.h without the legacy registers; pci.c has the modern ones. */

#pragma once

#include <stdint.h>
#include <pthread.h>
#include <xhyve/xhyve.h>

#define VRING_DESC_F_NEXT	(1 << 0)
#define VRING_DESC_F_WRITE	(1 << 1)
#define VRING_DESC_F_INDIRECT	(1 << 2)

struct virtio_desc { /* AKA vring_desc */
	uint64_t vd_addr; /* guest physical address */
	uint32_t vd_len; /* length of scatter/gather seg */
	uint16_t vd_flags; /* VRING_F_DESC_* */
	uint16_t vd_next; /* next desc if F_NEXT */
} __packed;

struct virtio_used { /* AKA vring_used_elem */
	uint32_t vu_idx; /* head of used descriptor chain */
	uint32_t vu_tlen; /* length written-to */
} __packed;

#define VRING_AVAIL_F_NO_INTERRUPT   1

struct vring_avail {
	uint16_t va_flags; /* VRING_AVAIL_F_* */
	uint16_t va_idx; /* counts to 65535, then cycles */
	uint16_t va_ring[]; /* size N */
/*	uint16_t va_used_event; -- after N ring entries */
} __packed __aligned(2);

#define	VRING_USED_F_NO_NOTIFY		1
struct vring_used {
	uint16_t vu_flags; /* VRING_USED_F_* */
	uint16_t vu_idx; /* counts to 65535, then cycles */
	struct virtio_used vu_ring[]; /* size N */
/*	uint16_t vu_avail_event; -- after N ring entries */
} __packed __aligned(2);

#define VIRTIO_TYPE_SOCK	19
#define	VIRTIO_VENDOR		0x1AF4
#define VIRTIO_DEV_SOCK		(0x1040 + VIRTIO_TYPE_SOCK)

#define	VTCFG_STATUS_ACK	0x01	/* guest OS has acknowledged dev */
#define	VTCFG_STATUS_DRIVER	0x02	/* guest OS driver is loaded */
#define	VTCFG_STATUS_DRIVER_OK	0x04	/* guest OS driver ready */
#define	VTCFG_STATUS_FEATURES_OK 0x08	/* both sides agree on the features */
#define	VTCFG_STATUS_FAILED	0x80	/* guest has given up on this dev */

#define	VTCFG_ISR_QUEUES	0x01	/* re-scan queues */

#define VIRTIO_MSI_NO_VECTOR	0xFFFF

/*
 * Feature flags.
 * Note: bits 0 through 23 are reserved to each device type.
 */
#define	VIRTIO_F_NOTIFY_ON_EMPTY	(1 << 24)
#define	VIRTIO_RING_F_INDIRECT_DESC	(1 << 28)
#define	VIRTIO_RING_F_EVENT_IDX		(1 << 29)
#define	VIRTIO_F_VERSION_1		(1ull << 32)

struct pci_devinst;
struct vqueue_info;

struct virtio_softc {
	struct virtio_consts *vs_vc; /* constants (see below) */
	pthread_mutex_t *vs_mtx; /* POSIX mutex */
	struct pci_devinst *vs_pi; /* PCI device instance */
	uint64_t vs_driver_caps; /* what the driver wrote */
	uint64_t vs_negotiated_caps; /* negotiated capabilities */
	uint32_t vs_feature_sel[2]; /* the device's, the driver's */
	struct vqueue_info *vs_queues; /* one per vc_nvq */
	int vs_curq; /* current queue */
	uint8_t vs_status; /* value from last status write */
	uint8_t vs_isr; /* ISR flags */
	uint16_t vs_msix_cfg_idx; /* MSI-X vector for config event */
};

struct virtio_consts {
	/* name of driver (for diagnostics) */
	const char *vc_name;
	/* number of virtual queues */
	int vc_nvq;
	/* size of dev-specific config regs */
	size_t vc_cfgsize;
	/* called on virtual device reset */
	void (*vc_reset)(void *);
	/* called on QNOTIFY if no VQ notify */
	void (*vc_qnotify)(void *, struct vqueue_info *);
	/* called to read config regs */
	int (*vc_cfgread)(void *, int, int, uint32_t *);
	/* called to write config regs */
	int (*vc_cfgwrite)(void *, int, int, uint32_t);
	/* called to apply negotiated features */
	void (*vc_apply_features)(void *, uint64_t);
	/* hypervisor-provided capabilities */
	uint64_t vc_hv_caps;
	/* called after the guest wrote a nonzero status, with vs_mtx held */
	void (*vc_set_status)(void *, uint8_t);
};

#define	VQ_ALLOC	0x01	/* the driver has enabled the queue */
struct vqueue_info {
	/* size of this queue (a power of 2) */
	uint16_t vq_qsize;
	uint16_t vq_qsize_max;
	/* called instead of vc_notify, if not NULL */
	void (*vq_notify)(void *, struct vqueue_info *);
	/* backpointer to softc */
	struct virtio_softc *vq_vs;
	/* we're the num'th queue in the softc */
	uint16_t vq_num;
	/* flags (see above) */
	uint16_t vq_flags;
	/* a recent value of vq_avail->va_idx */
	uint16_t vq_last_avail;
	/* saved vq_used->vu_idx; see vq_endchains_need_intr */
	uint16_t vq_save_used;
	/* MSI-X index, or VIRTIO_MSI_NO_VECTOR */
	uint16_t vq_msix_idx;
	/* where the guest put the three parts below */
	uint64_t vq_gpa[3];
	/* descriptor array */
	volatile struct virtio_desc *vq_desc;
	/* the "avail" ring */
	volatile struct vring_avail *vq_avail;
	/* the "used" ring */
	volatile struct vring_used *vq_used;
};

#define VQ_USED_EVENT_IDX(vq) \
	((vq)->vq_avail->va_ring[(vq)->vq_qsize])

/*
 * Is this ring ready for I/O?
 */
static inline int
vq_ring_ready(struct vqueue_info *vq)
{
	return (vq->vq_flags & VQ_ALLOC);
}

/*
 * Are there "available" descriptors?  (This does not count
 * how many, just returns True if there are some.)
 */
static inline int
vq_has_descs(struct vqueue_info *vq)
{
	return (vq_ring_ready(vq) && vq->vq_last_avail !=
	    __atomic_load_n(&vq->vq_avail->va_idx, __ATOMIC_ACQUIRE));
}

/*
 * Tell the guest whether it needs to notify us about new "available"
 * descriptors.  This is only a hint, notifications can still arrive.
 * After vq_kick_enable() the caller must check vq_has_descs() again.
 */
static inline void
vq_kick_disable(struct vqueue_info *vq)
{
	__atomic_store_n(&vq->vq_used->vu_flags, VRING_USED_F_NO_NOTIFY,
	    __ATOMIC_RELAXED);
}

static inline void
vq_kick_enable(struct vqueue_info *vq)
{
	__atomic_store_n(&vq->vq_used->vu_flags, 0, __ATOMIC_RELAXED);
	__atomic_thread_fence(__ATOMIC_SEQ_CST);
}

/*
 * Deliver an interrupt to guest on the given virtual queue.  Takes vs_mtx.
 */
void vq_interrupt(struct virtio_softc *vs, struct vqueue_info *vq);

struct iovec;
void vi_softc_linkup(struct virtio_softc *vs, struct virtio_consts *vc,
	void *dev_softc, struct pci_devinst *pi, struct vqueue_info *queues);
int vi_intr_init(struct virtio_softc *vs, int barnum, int use_msix);
void vi_reset_dev(struct virtio_softc *);
int vi_vq_enable(struct vqueue_info *vq);
static inline void vi_set_io_bar(UNUSED struct virtio_softc *vs, UNUSED int bar) { }
int vq_getchain(struct vqueue_info *vq, uint16_t *pidx, struct iovec *iov,
	int n_iov, uint16_t *flags);
void vq_retchain(struct vqueue_info *vq);
void vq_relchain(struct vqueue_info *vq, uint16_t idx, uint32_t iolen);
int vq_endchains_need_intr(struct vqueue_info *vq, int used_all_avail);
size_t vq_iov_total(const struct iovec *iov, int n);
void vq_iov_skip(struct iovec **iov, int *n, size_t bytes);
void vq_iov_clip(struct iovec *iov, int *n, size_t bytes);
void vq_iov_read(const struct iovec *iov, void *buf, size_t bytes);
void vq_iov_write(const struct iovec *iov, const void *buf, size_t bytes);

/* Where vi_pci_read() and vi_pci_write() have the parts of a modern device. */
#define VI_BAR_COMMON	0x0000
#define VI_BAR_ISR	0x1000
#define VI_BAR_DEVICE	0x2000
#define VI_BAR_NOTIFY	0x3000
#define VI_BAR_SIZE	0x4000
#define VI_COMMON_SIZE	56
#define VI_NOTIFY_MULTIPLIER	4
/* The caller holds vs_mtx. */
uint64_t vi_pci_read(int vcpu, struct pci_devinst *pi, int baridx,
	uint64_t offset, int size);
void vi_pci_write(int vcpu, struct pci_devinst *pi, int baridx, uint64_t offset,
	int size, uint64_t value);
