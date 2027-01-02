/*-
 * Copyright (c) 2013  Chris Torek <torek @ torek net>
 * Copyright (c) 2015 xhyve developers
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
 */

#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <pthread.h>
#include <sys/param.h>
#include <sys/uio.h>
#include <xhyve/support/misc.h>
#include <xhyve/xhyve.h>
#include <xhyve/pci_emul.h>
#include <xhyve/virtio.h>

/*
 * Functions for dealing with generalized "virtual devices" as
 * defined by <https://www.google.com/#output=search&q=virtio+spec>
 */

/*
 * In case we decide to relax the "virtio softc comes at the
 * front of virtio-based device softc" constraint, let's use
 * this to convert.
 */
#define DEV_SOFTC(vs) ((void *)(vs))

#define	VI_MAX 32
static struct virtio_softc *vi_all[VI_MAX];
static int vi_count;

void
vi_report(void)
{
	if (getenv("UVM_VMM_VIRTIO_LOG") == NULL)
		return;
	for (int i = 0; i < vi_count; i++) {
		struct virtio_softc *vs = vi_all[i];
		struct pci_devinst *pi = vs->vs_pi;

		fprintf(stderr, "%s: slot %d status 0x%x features 0x%x registers at %d, msi %d %jx/%jx, pin %d state %d\r\n", vs->vs_vc->vc_name,
		    pi->pi_slot, vs->vs_status, vs->vs_negotiated_caps, vs->vs_cfg_at, pi->pi_msi.enabled, (uintmax_t)pi->pi_msi.addr,
		    (uintmax_t)pi->pi_msi.msg_data, pi->pi_lintr.pin, pi->pi_lintr.state);
		for (int q = 0; q < vs->vs_vc->vc_nvq; q++) {
			struct vqueue_info *vq = &vs->vs_queues[q];

			if (!vq_ring_ready(vq)) {
				fprintf(stderr, "%s: queue %d not ready, page 0x%x, kicks %u\r\n", vs->vs_vc->vc_name, q, vq->vq_pfn, vq->vq_kicks);
				continue;
			}
			fprintf(stderr, "%s: queue %d kicks %u avail %u/0x%x taken %u used %u/0x%x", vs->vs_vc->vc_name, q, vq->vq_kicks,
			    vq->vq_avail->va_idx, vq->vq_avail->va_flags, vq->vq_last_avail, vq->vq_used->vu_idx, vq->vq_used->vu_flags);
			for (int d = 0; d < 3; d++) {
				volatile struct virtio_desc *e = &vq->vq_desc[d];
				uint8_t *b = e->vd_len < 65536 ? paddr_guest2host(e->vd_addr, e->vd_len < 48 ? e->vd_len : 48) : NULL;

				fprintf(stderr, " | %d: %u/0x%x/%u ", d, e->vd_len, e->vd_flags, e->vd_next);
				for (uint32_t n = 0; b != NULL && n < 48 && n < e->vd_len; n++)
					fprintf(stderr, "%02x", b[n]);
			}
			fprintf(stderr, "\r\n");
		}
	}
}

/*
 * Link a virtio_softc to its constants, the device softc, and
 * the PCI emulation.
 */
void
vi_softc_linkup(struct virtio_softc *vs, struct virtio_consts *vc,
		void *dev_softc, struct pci_devinst *pi,
		struct vqueue_info *queues)
{
	int i;

	/* vs and dev_softc addresses must match */
	assert((void *)vs == dev_softc);
	vs->vs_vc = vc;
	vs->vs_pi = pi;
	pi->pi_arg = vs;

	vs->vs_queues = queues;
	for (i = 0; i < vc->vc_nvq; i++) {
		queues[i].vq_vs = vs;
		queues[i].vq_num = (uint16_t) i;
	}
}

/*
 * Reset device (device-wide).  This erases all queues, i.e.,
 * all the queues become invalid (though we don't wipe out the
 * internal pointers, we just clear the VQ_ALLOC flag).
 *
 * It resets negotiated features to "none".
 *
 * If MSI-X is enabled, this also resets all the vectors to NO_VECTOR.
 */
void
vi_reset_dev(struct virtio_softc *vs)
{
	struct vqueue_info *vq;
	int i, nvq;

	nvq = vs->vs_vc->vc_nvq;
	for (vq = vs->vs_queues, i = 0; i < nvq; vq++, i++) {
		vq->vq_flags = 0;
		vq->vq_last_avail = 0;
		vq->vq_save_used = 0;
		vq->vq_pfn = 0;
		vq->vq_msix_idx = VIRTIO_MSI_NO_VECTOR;
	}
	vs->vs_negotiated_caps = 0;
	vs->vs_curq = 0;
	/* vs->vs_status = 0; -- redundant */
	if (vs->vs_isr && vs->vs_pi->pi_lintr.pin > 0)
		pci_lintr_deassert(vs->vs_pi);
	vs->vs_isr = 0;
	vs->vs_msix_cfg_idx = VIRTIO_MSI_NO_VECTOR;
	vs->vs_cfg_read = 0;
}

/*
 * The device's own registers begin at 24 with MSI-X and at 20 without. The drivers of macOS 12 to 15.0 take 24 with plain MSI
 * too: they read the whole block from there, byte by byte, and divide by a block size of 0. The first use after a reset tells
 * them apart, as no other driver begins at 24, the middle of the capacity, the MAC address or the vsock address (a console's may:
 * number of ports), or uses 20 and 22, the vectors' numbers with MSI-X, as 2 bytes.
 */
static uint64_t
vi_config_at(struct virtio_softc *vs, uint64_t offset, int size)
{
	if (pci_msix_enabled(vs->vs_pi))
		return (VTCFG_R_CFG1);
	if (!vs->vs_cfg_read && offset >= VTCFG_R_CFG0 && !(vs->vs_flags & VIRTIO_CFG_AT_20)) {
		if (offset == VTCFG_R_CFG1 || (size == 2 && (offset == VTCFG_R_CFGVEC || offset == VTCFG_R_QVEC)))
			vs->vs_cfg_at = VTCFG_R_CFG1;
		else if (offset == VTCFG_R_CFG0)
			vs->vs_cfg_at = VTCFG_R_CFG0;
		vs->vs_cfg_read = 1;
	}
	return (vs->vs_cfg_at ? vs->vs_cfg_at : VTCFG_R_CFG0);
}

/* UVM_VMM_VIRTIO_LOG=1: what a driver does with a device, without its queues' work. */
static void
vi_log(struct virtio_softc *vs, const char *what, uint64_t offset, int size, uint64_t value)
{
	static int on = -1;

	if (on < 0)
		on = getenv("UVM_VMM_VIRTIO_LOG") != NULL;
	if (on && vs->vs_logged < 200 && offset != VTCFG_R_QNOTIFY && offset != VTCFG_R_ISR && !(size == 1 && offset > VTCFG_R_CFG1)) {
		vs->vs_logged++;
		fprintf(stderr, "%s: %s %d/%d %jx\r\n", vs->vs_vc->vc_name, what, (int)offset, size, (uintmax_t)value);
	}
}

/*
 * Set I/O BAR (usually 0) to map PCI config registers.
 */
void
vi_set_io_bar(struct virtio_softc *vs, int barnum)
{
	size_t size;

	/*
	 * ??? should we use CFG0 if MSI-X is disabled?
	 * Existing code did not...
	 */
	size = VTCFG_R_CFG1 + vs->vs_vc->vc_cfgsize;
	pci_emul_alloc_bar(vs->vs_pi, barnum, PCIBAR_IO, size);
}

/*
 * Initialize MSI-X vector capabilities if we're to use MSI-X,
 * or MSI capabilities if not.
 *
 * We assume we want one MSI-X vector per queue, here, plus one
 * for the config vec.
 */
int
vi_intr_init(struct virtio_softc *vs, int barnum, int use_msix)
{
	int nvec;

	if (vi_count < VI_MAX)
		vi_all[vi_count++] = vs;

	if (use_msix) {
		vs->vs_flags |= VIRTIO_USE_MSIX;
		VS_LOCK(vs);
		vi_reset_dev(vs); /* set all vectors to NO_VECTOR */
		VS_UNLOCK(vs);
		nvec = vs->vs_vc->vc_nvq + 1;
		if (pci_emul_add_msixcap(vs->vs_pi, nvec, barnum))
			return (1);
	} else
		vs->vs_flags &= ~VIRTIO_USE_MSIX;

	/* Only 1 MSI vector for bhyve. UVM_VMM_VIRTIO_MSI=0 with -W: there is only the legacy interrupt. */
	const char *msi = getenv("UVM_VMM_VIRTIO_MSI");
	if (use_msix || msi == NULL || *msi != '0')
		pci_emul_add_msicap(vs->vs_pi, 1);

	/*
	 * Legacy interrupts are mandatory for virtio devices. But macOS takes one wherever there is one, and then writes to the
	 * IOAPIC four times for each interrupt. UVM_VMM_VIRTIO_PIN=0 with -W: there is only MSI.
	 */
	const char *pin = getenv("UVM_VMM_VIRTIO_PIN");
	if (use_msix || pin == NULL || *pin != '0')
		pci_lintr_request(vs->vs_pi);

	return (0);
}

/*
 * Initialize the currently-selected virtio queue (vs->vs_curq).
 * The guest just gave us a page frame number, from which we can
 * calculate the addresses of the queue.
 */
static void
vi_vq_init(struct virtio_softc *vs, uint32_t pfn)
{
	struct vqueue_info *vq;
	uint64_t phys;
	size_t size;
	char *base;

	vq = &vs->vs_queues[vs->vs_curq];
	vq->vq_pfn = pfn;
	/* Legacy drivers remove a queue by writing 0. */
	if (pfn == 0) {
		vq->vq_flags = 0;
		return;
	}
	phys = (uint64_t)pfn << VRING_PFN;
	size = vring_size(vq->vq_qsize);
	base = paddr_guest2host(phys, size);
	if (base == NULL) {
		fprintf(stderr, "%s: queue %d at 0x%jx is not in memory\r\n",
		    vs->vs_vc->vc_name, vs->vs_curq, (uintmax_t)phys);
		vq->vq_flags = 0;
		return;
	}

	/* First page(s) are descriptors... */
	vq->vq_desc = (struct virtio_desc *)base;
	base += vq->vq_qsize * sizeof(struct virtio_desc);

	/* ... immediately followed by "avail" ring (entirely uint16_t's) */
	vq->vq_avail = (struct vring_avail *)base;
	base += (2 + vq->vq_qsize + 1) * sizeof(uint16_t);

	/* Then it's rounded up to the next page... */
	base = (char *) roundup2(((uintptr_t) base), ((uintptr_t) VRING_ALIGN));

	/* ... and the last page(s) are the used ring. */
	vq->vq_used = (struct vring_used *)base;

	/* Mark queue as allocated, and start at 0 when we use it. */
	vq->vq_flags = VQ_ALLOC;
	vq->vq_last_avail = 0;
	vq->vq_save_used = 0;
}

void
vq_disable(struct vqueue_info *vq)
{
	fprintf(stderr, "%s: bad request in queue %d, ignoring the queue until "
	    "the guest sets it up again\r\n", vq->vq_vs->vs_vc->vc_name,
	    vq->vq_num);
	vq->vq_flags = 0;
}

void
vq_endchains(struct vqueue_info *vq, int used_all_avail)
{
	if (vq_endchains_need_intr(vq, used_all_avail))
		vq_interrupt(vq->vq_vs, vq);
}

/* For callers that hold vs_mtx, as every notify function does. */
void
vq_endchains_locked(struct vqueue_info *vq, int used_all_avail)
{
	if (vq_endchains_need_intr(vq, used_all_avail))
		vq_interrupt_locked(vq->vq_vs, vq);
}

/* Note: these are in sorted order to make for a fast search */
static struct config_reg {
	uint16_t	cr_offset;	/* register offset */
	uint8_t		cr_size;	/* size (bytes) */
	uint8_t		cr_ro;		/* true => reg is read only */
	const char	*cr_name;	/* name of reg */
} config_regs[] = {
	{ VTCFG_R_HOSTCAP,	4, 1, "HOSTCAP" },
	{ VTCFG_R_GUESTCAP,	4, 0, "GUESTCAP" },
	{ VTCFG_R_PFN,		4, 0, "PFN" },
	{ VTCFG_R_QNUM,		2, 1, "QNUM" },
	{ VTCFG_R_QSEL,		2, 0, "QSEL" },
	{ VTCFG_R_QNOTIFY,	2, 0, "QNOTIFY" },
	{ VTCFG_R_STATUS,	1, 0, "STATUS" },
	{ VTCFG_R_ISR,		1, 0, "ISR" },
	{ VTCFG_R_CFGVEC,	2, 0, "CFGVEC" },
	{ VTCFG_R_QVEC,		2, 0, "QVEC" },
};

static inline struct config_reg *
vi_find_cr(int offset) {
	u_int hi, lo, mid;
	struct config_reg *cr;

	lo = 0;
	hi = sizeof(config_regs) / sizeof(*config_regs) - 1;
	while (hi >= lo) {
		mid = (hi + lo) >> 1;
		cr = &config_regs[mid];
		if (cr->cr_offset == offset)
			return (cr);
		if (cr->cr_offset < offset)
			lo = mid + 1;
		else
			hi = mid - 1;
	}
	return (NULL);
}

/*
 * Handle pci config space reads.
 * If it's to the MSI-X info, do that.
 * If it's part of the virtio standard stuff, do that.
 * Otherwise dispatch to the actual driver.
 */
uint64_t
vi_pci_read(UNUSED int vcpu, struct pci_devinst *pi, int baridx,
	uint64_t offset, int size)
{
	struct virtio_softc *vs = pi->pi_arg;
	struct virtio_consts *vc;
	struct config_reg *cr;
	uint64_t virtio_config_size, max;
	const char *name;
	uint32_t newoff;
	uint32_t value;
	int error;

	if (vs->vs_flags & VIRTIO_USE_MSIX) {
		if (baridx == pci_msix_table_bar(pi) ||
		    baridx == pci_msix_pba_bar(pi)) {
			return (pci_emul_msix_tread(pi, offset, size));
		}
	}

	/* XXX probably should do something better than just assert() */
	assert(baridx == 0);

	if (vs->vs_mtx)
		pthread_mutex_lock(vs->vs_mtx);

	vc = vs->vs_vc;
	name = vc->vc_name;
	value = size == 1 ? 0xff : size == 2 ? 0xffff : 0xffffffff;

	if (size != 1 && size != 2 && size != 4)
		goto bad;

	virtio_config_size = vi_config_at(vs, offset, size);

	if (offset >= virtio_config_size) {
		/*
		 * Subtract off the standard size (including MSI-X
		 * registers if enabled) and dispatch to underlying driver.
		 * If that fails, fall into general code.
		 */
		newoff = (uint32_t) (offset - virtio_config_size);
		max = vc->vc_cfgsize ? vc->vc_cfgsize : 0x100000000;
		if ((newoff + ((unsigned) size)) > max)
			goto bad;
		if (vc->vc_cfgread != NULL)
			error = (*vc->vc_cfgread)(DEV_SOFTC(vs), ((int) newoff), size, &value);
		else
			error = 0;
		if (!error)
			goto done;
	}

bad:
	cr = vi_find_cr((int) offset);
	if (cr == NULL || cr->cr_size != size) {
		if (cr != NULL) {
			/* offset must be OK, so size must be bad */
			fprintf(stderr,
			    "%s: read from %s: bad size %d\r\n",
			    name, cr->cr_name, size);
		} else {
			fprintf(stderr,
			    "%s: read from bad offset/size %jd/%d\r\n",
			    name, (uintmax_t)offset, size);
		}
		goto done;
	}

	switch (offset) {
	case VTCFG_R_HOSTCAP:
		value = (uint32_t) vc->vc_hv_caps;
		break;
	case VTCFG_R_GUESTCAP:
		value = vs->vs_negotiated_caps;
		break;
	case VTCFG_R_PFN:
		if (vs->vs_curq < vc->vc_nvq)
			value = vs->vs_queues[vs->vs_curq].vq_pfn;
		break;
	case VTCFG_R_QNUM:
		value = vs->vs_curq < vc->vc_nvq ?
		    vs->vs_queues[vs->vs_curq].vq_qsize : 0;
		break;
	case VTCFG_R_QSEL:
		value = (uint32_t) (vs->vs_curq);
		break;
	case VTCFG_R_QNOTIFY:
		value = 0;	/* XXX */
		break;
	case VTCFG_R_STATUS:
		value = vs->vs_status;
		break;
	case VTCFG_R_ISR:
		value = vs->vs_isr;
		vs->vs_isr = 0;		/* a read clears this flag */
		if (value && pi->pi_lintr.pin > 0)
			pci_lintr_deassert(pi);
		break;
	case VTCFG_R_CFGVEC:
		value = vs->vs_msix_cfg_idx;
		break;
	case VTCFG_R_QVEC:
		value = vs->vs_curq < vc->vc_nvq ?
		    vs->vs_queues[vs->vs_curq].vq_msix_idx :
		    VIRTIO_MSI_NO_VECTOR;
		break;
	}
done:
	vi_log(vs, "read", offset, size, value);
	if (vs->vs_mtx)
		pthread_mutex_unlock(vs->vs_mtx);
	return (value);
}

/*
 * Handle pci config space writes.
 * If it's to the MSI-X info, do that.
 * If it's part of the virtio standard stuff, do that.
 * Otherwise dispatch to the actual driver.
 */
void
vi_pci_write(UNUSED int vcpu, struct pci_devinst *pi, int baridx,
	uint64_t offset, int size, uint64_t value)
{
	struct virtio_softc *vs = pi->pi_arg;
	struct vqueue_info *vq;
	struct virtio_consts *vc;
	struct config_reg *cr;
	uint64_t virtio_config_size, max;
	const char *name;
	uint32_t newoff;
	int error;

	if (vs->vs_flags & VIRTIO_USE_MSIX) {
		if (baridx == pci_msix_table_bar(pi) ||
		    baridx == pci_msix_pba_bar(pi)) {
			pci_emul_msix_twrite(pi, offset, size, value);
			return;
		}
	}

	/* XXX probably should do something better than just assert() */
	assert(baridx == 0);

	if (vs->vs_mtx)
		pthread_mutex_lock(vs->vs_mtx);

	vc = vs->vs_vc;
	name = vc->vc_name;

	if (size != 1 && size != 2 && size != 4)
		goto bad;

	virtio_config_size = vi_config_at(vs, offset, size);
	vi_log(vs, "write", offset, size, value);

	if (offset >= virtio_config_size) {
		/*
		 * Subtract off the standard size (including MSI-X
		 * registers if enabled) and dispatch to underlying driver.
		 */
		newoff = (uint32_t) (offset - virtio_config_size);
		max = vc->vc_cfgsize ? vc->vc_cfgsize : 0x100000000;
		if ((newoff + ((unsigned) size)) > max)
			goto bad;
		if (vc->vc_cfgwrite != NULL)
			error = (*vc->vc_cfgwrite)(DEV_SOFTC(vs), ((int) newoff), size,
				((uint32_t) value));
		else
			error = 0;
		if (!error)
			goto done;
	}

bad:
	cr = vi_find_cr((int) offset);
	if (cr == NULL || cr->cr_size != size || cr->cr_ro) {
		if (cr != NULL) {
			/* offset must be OK, wrong size and/or reg is R/O */
			if (cr->cr_size != size)
				fprintf(stderr,
				    "%s: write to %s: bad size %d\r\n",
				    name, cr->cr_name, size);
			if (cr->cr_ro)
				fprintf(stderr,
				    "%s: write to read-only reg %s\r\n",
				    name, cr->cr_name);
		} else {
			fprintf(stderr,
			    "%s: write to bad offset/size %jd/%d\r\n",
			    name, (uintmax_t)offset, size);
		}
		goto done;
	}

	switch (offset) {
	case VTCFG_R_GUESTCAP:
		vs->vs_negotiated_caps = (uint32_t) (value & vc->vc_hv_caps);
		if (vc->vc_apply_features)
			(*vc->vc_apply_features)(DEV_SOFTC(vs),
			    vs->vs_negotiated_caps);
		break;
	case VTCFG_R_PFN:
		if (vs->vs_curq >= vc->vc_nvq)
			goto bad_qindex;
		vi_vq_init(vs, ((uint32_t) value));
		break;
	case VTCFG_R_QSEL:
		/*
		 * Note that the guest is allowed to select an
		 * invalid queue; we just need to return a QNUM
		 * of 0 while the bad queue is selected.
		 */
		vs->vs_curq = (int) value;
		break;
	case VTCFG_R_QNOTIFY:
		if (value >= ((uint64_t) vc->vc_nvq)) {
			fprintf(stderr, "%s: queue %d notify out of range\r\n",
				name, (int)value);
			goto done;
		}
		vq = &vs->vs_queues[value];
		vq->vq_kicks++;
		if (vq->vq_notify)
			(*vq->vq_notify)(DEV_SOFTC(vs), vq);
		else if (vc->vc_qnotify)
			(*vc->vc_qnotify)(DEV_SOFTC(vs), vq);
		else
			fprintf(stderr,
			    "%s: qnotify queue %d: missing vq/vc notify\r\n",
				name, (int)value);
		break;
	case VTCFG_R_STATUS:
		vs->vs_status = (uint8_t) value;
		if (value == 0)
			(*vc->vc_reset)(DEV_SOFTC(vs));
		else if (vc->vc_set_status)
			(*vc->vc_set_status)(DEV_SOFTC(vs), (uint8_t) value);
		break;
	case VTCFG_R_CFGVEC:
		vs->vs_msix_cfg_idx = (uint16_t) value;
		break;
	case VTCFG_R_QVEC:
		if (vs->vs_curq >= vc->vc_nvq)
			goto bad_qindex;
		vq = &vs->vs_queues[vs->vs_curq];
		vq->vq_msix_idx = (uint16_t) value;
		break;
	}
	goto done;

bad_qindex:
	fprintf(stderr,
	    "%s: write config reg %s: curq %d >= max %d\r\n",
	    name, cr->cr_name, vs->vs_curq, vc->vc_nvq);
done:
	if (vs->vs_mtx)
		pthread_mutex_unlock(vs->vs_mtx);
}
