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

#include <stddef.h>
#include <sys/uio.h>
#include <xhyve/pci_emul.h>
#include <xhyve/virtio.h>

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

/* The queues' sizes are now the largest that the driver may choose. */
int
vi_intr_init(struct virtio_softc *vs, UNUSED int barnum, UNUSED int use_msix)
{
	int i;

	for (i = 0; i < vs->vs_vc->vc_nvq; i++)
		vs->vs_queues[i].vq_qsize_max = vs->vs_queues[i].vq_qsize;
	vi_reset_dev(vs);
	return (0);
}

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
		vq->vq_qsize = vq->vq_qsize_max;
		memset(vq->vq_gpa, 0, sizeof(vq->vq_gpa));
		vq->vq_msix_idx = VIRTIO_MSI_NO_VECTOR;
	}
	vs->vs_negotiated_caps = 0;
	vs->vs_driver_caps = 0;
	vs->vs_feature_sel[0] = vs->vs_feature_sel[1] = 0;
	vs->vs_curq = 0;
	vs->vs_isr = 0;
	vs->vs_msix_cfg_idx = VIRTIO_MSI_NO_VECTOR;
}

/* False if the rings are misaligned or not in the guest's memory. */
int
vi_vq_enable(struct vqueue_info *vq)
{
	size_t n = vq->vq_qsize;

	if ((vq->vq_gpa[0] & 15) || (vq->vq_gpa[1] & 1) || (vq->vq_gpa[2] & 3))
		return (0);
	vq->vq_desc = paddr_guest2host(vq->vq_gpa[0],
	    n * sizeof(struct virtio_desc));
	vq->vq_avail = paddr_guest2host(vq->vq_gpa[1],
	    (3 + n) * sizeof(uint16_t));
	vq->vq_used = paddr_guest2host(vq->vq_gpa[2],
	    3 * sizeof(uint16_t) + n * sizeof(struct virtio_used));
	/*
	 * macOS 11.0's driver leaves out the upper half of the used ring's
	 * address; it allocates the three parts in one piece.
	 */
	if (vq->vq_used == NULL && vq->vq_gpa[2] >> 32 == 0) {
		vq->vq_gpa[2] |= vq->vq_gpa[1] & ~(uint64_t)UINT32_MAX;
		if (vq->vq_gpa[2] < vq->vq_gpa[1])
			vq->vq_gpa[2] += 1ull << 32;
		vq->vq_used = paddr_guest2host(vq->vq_gpa[2],
		    3 * sizeof(uint16_t) + n * sizeof(struct virtio_used));
	}
	if (vq->vq_desc == NULL || vq->vq_avail == NULL || vq->vq_used == NULL)
		return (0);
	vq->vq_last_avail = 0;
	vq->vq_save_used = 0;
	vq->vq_flags = VQ_ALLOC;
	return (1);
}

/*
 * Helper inline for vq_getchain(): record the i'th "real"
 * descriptor.
 */
static inline int
_vq_record(int i, volatile struct virtio_desc *vd, struct iovec *iov, int n_iov,
	uint16_t *flags)
{
	uint32_t len;

	if (i >= n_iov)
		return (0);
	len = vd->vd_len;
	iov[i].iov_base = paddr_guest2host(vd->vd_addr, len);
	iov[i].iov_len = len;
	if (flags != NULL)
		flags[i] = vd->vd_flags;
	return (iov[i].iov_base == NULL ? -1 : 0);
}
#define	VQ_MAX_DESCRIPTORS	512	/* see below */

/*
 * Examine the chain of descriptors starting at the "next one" to
 * make sure that they describe a sensible request.  If so, return
 * the number of "real" descriptors that would be needed/used in
 * acting on this request.  This may be smaller than the number of
 * available descriptors, e.g., if there are two available but
 * they are two separate requests, this just returns 1.  Or, it
 * may be larger: if there are indirect descriptors involved,
 * there may only be one descriptor available but it may be an
 * indirect pointing to eight more.  We return 8 in this case,
 * i.e., we do not count the indirect descriptors, only the "real"
 * ones.
 *
 * Basically, this vets the vd_flags and vd_next field of each
 * descriptor and tells you how many are involved.  Since some may
 * be indirect, this also needs the vmctx (in the pci_devinst
 * at vs->vs_pi) so that it can find indirect descriptors.
 *
 * As we process each descriptor, we copy and adjust it (guest to
 * host address wise, also using the vmtctx) into the given iov[]
 * array (of the given size).  If the array overflows, we stop
 * placing values into the array but keep processing descriptors,
 * up to VQ_MAX_DESCRIPTORS, before giving up and returning -1.
 * So you, the caller, must not assume that iov[] is as big as the
 * return value (you can process the same thing twice to allocate
 * a larger iov array if needed, or supply a zero length to find
 * out how much space is needed).
 *
 * If you want to verify the WRITE flag on each descriptor, pass a
 * non-NULL "flags" pointer to an array of "uint16_t" of the same size
 * as n_iov and we'll copy each vd_flags field after unwinding any
 * indirects.
 *
 * If some descriptor(s) are invalid, this prints a diagnostic message
 * and returns -1.  If no descriptors are ready now it simply returns 0.
 *
 * You are assumed to have done a vq_ring_ready() if needed (note
 * that vq_has_descs() does one).
 */
int
vq_getchain(struct vqueue_info *vq, uint16_t *pidx, struct iovec *iov,
	int n_iov, uint16_t *flags)
{
	int i;
	u_int ndesc, n_indir;
	u_int idx, next;
	volatile struct virtio_desc *vdir, *vindir, *vp;
	struct virtio_softc *vs;
	const char *name;

	vs = vq->vq_vs;
	name = vs->vs_vc->vc_name;

	/*
	 * Note: it's the responsibility of the guest not to
	 * update vq->vq_avail->va_idx until all of the descriptors
         * the guest has written are valid (including all their
         * vd_next fields and vd_flags).
	 *
	 * Compute (last_avail - va_idx) in integers mod 2**16.  This is
	 * the number of descriptors the device has made available
	 * since the last time we updated vq->vq_last_avail.
	 *
	 * We just need to do the subtraction as an unsigned int,
	 * then trim off excess bits.
	 */
	idx = vq->vq_last_avail;
	ndesc = (uint16_t)((u_int)__atomic_load_n(&vq->vq_avail->va_idx,
	    __ATOMIC_ACQUIRE) - idx);
	if (ndesc == 0)
		return (0);
	if (ndesc > vq->vq_qsize) {
		/* XXX need better way to diagnose issues */
		fprintf(stderr,
		    "%s: ndesc (%u) out of range, driver confused?\r\n",
		    name, (u_int)ndesc);
		return (-1);
	}

	/*
	 * Now count/parse "involved" descriptors starting from
	 * the head of the chain.
	 *
	 * To prevent loops, we could be more complicated and
	 * check whether we're re-visiting a previously visited
	 * index, but we just abort if the count gets excessive.
	 */
	*pidx = next = vq->vq_avail->va_ring[idx & (vq->vq_qsize - 1)];
	vq->vq_last_avail++;
	for (i = 0; i < VQ_MAX_DESCRIPTORS; next = vdir->vd_next) {
		if (next >= vq->vq_qsize) {
			fprintf(stderr,
			    "%s: descriptor index %u out of range, "
			    "driver confused?\r\n",
			    name, next);
			return (-1);
		}
		vdir = &vq->vq_desc[next];
		if ((vdir->vd_flags & VRING_DESC_F_INDIRECT) == 0) {
			if (_vq_record(i, vdir, iov, n_iov, flags) != 0)
				goto badaddr;
			i++;
		} else if ((vs->vs_vc->vc_hv_caps &
		    VIRTIO_RING_F_INDIRECT_DESC) == 0) {
			fprintf(stderr,
			    "%s: descriptor has forbidden INDIRECT flag, "
			    "driver confused?\r\n",
			    name);
			return (-1);
		} else {
			uint32_t len = vdir->vd_len;

			n_indir = len / 16;
			if ((len & 0xf) || n_indir == 0) {
				fprintf(stderr,
				    "%s: invalid indir len 0x%x, "
				    "driver confused?\r\n",
				    name, len);
				return (-1);
			}
			vindir = paddr_guest2host(vdir->vd_addr, len);
			if (vindir == NULL)
				goto badaddr;
			/*
			 * Indirects start at the 0th, then follow
			 * their own embedded "next"s until those run
			 * out.  Each one's indirect flag must be off
			 * (we don't really have to check, could just
			 * ignore errors...).
			 */
			next = 0;
			for (;;) {
				vp = &vindir[next];
				if (vp->vd_flags & VRING_DESC_F_INDIRECT) {
					fprintf(stderr,
					    "%s: indirect desc has INDIR flag,"
					    " driver confused?\r\n",
					    name);
					return (-1);
				}
				if (_vq_record(i, vp, iov, n_iov, flags) != 0)
					goto badaddr;
				if (++i > VQ_MAX_DESCRIPTORS)
					goto loopy;
				if ((vp->vd_flags & VRING_DESC_F_NEXT) == 0)
					break;
				next = vp->vd_next;
				if (next >= n_indir) {
					fprintf(stderr,
					    "%s: invalid next %u > %u, "
					    "driver confused?\r\n",
					    name, (u_int)next, n_indir);
					return (-1);
				}
			}
		}
		if ((vdir->vd_flags & VRING_DESC_F_NEXT) == 0)
			return (i);
	}
loopy:
	fprintf(stderr,
	    "%s: descriptor loop? count > %d - driver confused?\r\n",
	    name, i);
	return (-1);
badaddr:
	fprintf(stderr,
	    "%s: descriptor address is not in memory, driver confused?\r\n",
	    name);
	return (-1);
}

/*
 * Return the currently-first request chain back to the available queue.
 *
 * (This chain is the one you handled when you called vq_getchain()
 * and used its positive return value.)
 */
void
vq_retchain(struct vqueue_info *vq)
{

	vq->vq_last_avail--;
}

/*
 * Return specified request chain to the guest, setting its I/O length
 * to the provided value.
 *
 * (This chain is the one you handled when you called vq_getchain()
 * and used its positive return value.)
 */
void
vq_relchain(struct vqueue_info *vq, uint16_t idx, uint32_t iolen)
{
	uint16_t uidx, mask;
	volatile struct vring_used *vuh;
	volatile struct virtio_used *vue;

	/*
	 * Notes:
	 *  - mask is N-1 where N is a power of 2 so computes x % N
	 *  - vuh points to the "used" data shared with guest
	 *  - vue points to the "used" ring entry we want to update
	 *  - head is the same value we compute in vq_iovecs().
	 *
	 * (I apologize for the two fields named vu_idx; the
	 * virtio spec calls the one that vue points to, "id"...)
	 */
	mask = vq->vq_qsize - 1;
	vuh = vq->vq_used;

	uidx = vuh->vu_idx;
	vue = &vuh->vu_ring[uidx++ & mask];
	vue->vu_idx = idx;
	vue->vu_tlen = iolen;
	__atomic_store_n(&vuh->vu_idx, uidx, __ATOMIC_RELEASE);
}

/*
 * Driver has finished processing "available" chains and calling
 * vq_relchain on each one.  If driver used all the available
 * chains, used_all should be set.
 *
 * If the "used" index moved we may need to inform the guest, i.e.,
 * deliver an interrupt.  Even if the used index did NOT move we
 * may need to deliver an interrupt, if the avail ring is empty and
 * we are supposed to interrupt on empty.
 *
 * Note that used_all_avail is provided by the caller because it's
 * a snapshot of the ring state when he decided to finish interrupt
 * processing -- it's possible that descriptors became available after
 * that point.  (It's also typically a constant 1/True as well.)
 *
 * vq_endchains_need_intr() is for callers that can't take vs_mtx here:
 * when it returns nonzero they must call vq_interrupt() later.
 */
int
vq_endchains_need_intr(struct vqueue_info *vq, int used_all_avail)
{
	struct virtio_softc *vs;
	uint16_t event_idx, new_idx, old_idx;
	int intr;

	/*
	 * Interrupt generation: if we're using EVENT_IDX,
	 * interrupt if we've crossed the event threshold.
	 * Otherwise interrupt is generated if we added "used" entries,
	 * but suppressed by VRING_AVAIL_F_NO_INTERRUPT.
	 *
	 * In any case, though, if NOTIFY_ON_EMPTY is set and the
	 * entire avail was processed, we need to interrupt always.
	 */
	vs = vq->vq_vs;
	old_idx = vq->vq_save_used;
	vq->vq_save_used = new_idx = vq->vq_used->vu_idx;
	/*
	 * The guest clears NO_INTERRUPT (or moves the event index) and then
	 * looks at vu_idx; we wrote vu_idx and now look at NO_INTERRUPT.
	 * Without a full barrier both can miss the other's write.
	 */
	__atomic_thread_fence(__ATOMIC_SEQ_CST);
	if (used_all_avail &&
	    (vs->vs_negotiated_caps & VIRTIO_F_NOTIFY_ON_EMPTY))
		intr = 1;
	else if (vs->vs_negotiated_caps & VIRTIO_RING_F_EVENT_IDX) {
		event_idx = VQ_USED_EVENT_IDX(vq);
		/*
		 * This calculation is per docs and the kernel
		 * (see src/sys/dev/virtio/virtio_ring.h).
		 */
		intr = (uint16_t)(new_idx - event_idx - 1) <
			(uint16_t)(new_idx - old_idx);
	} else {
		intr = new_idx != old_idx &&
		    !(__atomic_load_n(&vq->vq_avail->va_flags,
		    __ATOMIC_RELAXED) & VRING_AVAIL_F_NO_INTERRUPT);
	}
	return (intr);
}

/*
 * Helpers for chains whose layout the guest is free to choose.  The caller
 * makes sure that they are long enough.
 */
size_t
vq_iov_total(const struct iovec *iov, int n)
{
	size_t total = 0;

	while (n-- > 0)
		total += (iov++)->iov_len;
	return (total);
}

void
vq_iov_skip(struct iovec **iov, int *n, size_t bytes)
{
	while (*n > 0 && bytes >= (*iov)->iov_len) {
		bytes -= (*iov)->iov_len;
		(*iov)++;
		(*n)--;
	}
	if (*n > 0) {
		(*iov)->iov_base = (char *)(*iov)->iov_base + bytes;
		(*iov)->iov_len -= bytes;
	}
}

void
vq_iov_clip(struct iovec *iov, int *n, size_t bytes)
{
	int i;

	for (i = 0; i < *n && bytes > 0; i++) {
		if (iov[i].iov_len > bytes)
			iov[i].iov_len = bytes;
		bytes -= iov[i].iov_len;
	}
	*n = i;
}

void
vq_iov_read(const struct iovec *iov, void *buf, size_t bytes)
{
	for (; bytes > 0; iov++) {
		size_t c = min(bytes, iov->iov_len);

		memcpy(buf, iov->iov_base, c);
		buf = (char *)buf + c;
		bytes -= c;
	}
}

void
vq_iov_write(const struct iovec *iov, const void *buf, size_t bytes)
{
	for (; bytes > 0; iov++) {
		size_t c = min(bytes, iov->iov_len);

		memcpy(iov->iov_base, buf, c);
		buf = (const char *)buf + c;
		bytes -= c;
	}
}

/* struct virtio_pci_common_cfg of the specification, section 4.1.4.3. */
struct common {
	uint32_t device_feature_select, device_feature;
	uint32_t driver_feature_select, driver_feature;
	uint16_t config_msix_vector, num_queues;
	uint8_t device_status, config_generation;
	uint16_t queue_select, queue_size, queue_msix_vector, queue_enable,
	    queue_notify_off;
	uint64_t queue[3];
};
_Static_assert(sizeof(struct common) == VI_COMMON_SIZE, "common");

static struct vqueue_info *
vi_curq(struct virtio_softc *vs)
{
	return (vs->vs_curq < vs->vs_vc->vc_nvq ? &vs->vs_queues[vs->vs_curq] :
	    NULL);
}

static void
vi_common_get(struct virtio_softc *vs, struct common *c)
{
	struct vqueue_info *vq = vi_curq(vs);
	uint32_t *sel = vs->vs_feature_sel;

	*c = (struct common) {
		.device_feature_select = sel[0],
		.device_feature = sel[0] > 1 ? 0 :
		    (uint32_t)(vs->vs_vc->vc_hv_caps >> 32 * sel[0]),
		.driver_feature_select = sel[1],
		.driver_feature = sel[1] > 1 ? 0 :
		    (uint32_t)(vs->vs_driver_caps >> 32 * sel[1]),
		.config_msix_vector = vs->vs_msix_cfg_idx,
		.num_queues = (uint16_t)vs->vs_vc->vc_nvq,
		.device_status = vs->vs_status,
		.queue_select = (uint16_t)vs->vs_curq,
	};
	if (vq == NULL)
		return;
	c->queue_size = vq->vq_qsize;
	c->queue_msix_vector = vq->vq_msix_idx;
	c->queue_enable = vq_ring_ready(vq) != 0;
	c->queue_notify_off = vq->vq_num;
	memcpy(c->queue, vq->vq_gpa, sizeof(c->queue));
}

static void
vi_set_status(struct virtio_softc *vs, uint8_t status)
{
	uint64_t unknown = vs->vs_driver_caps & ~vs->vs_vc->vc_hv_caps;

	NOTE("status %#x, was %#x", status, vs->vs_status);
	if (status == 0) {
		vs->vs_status = 0;
		(*vs->vs_vc->vc_reset)(vs);
		return;
	}
	if (unknown != 0) {
		NOTE("the driver wants features %#llx that were not offered",
		    (unsigned long long)unknown);
		status &= (uint8_t)~(VTCFG_STATUS_FEATURES_OK |
		    VTCFG_STATUS_DRIVER_OK);
	}
	if ((status & (VTCFG_STATUS_FEATURES_OK | VTCFG_STATUS_DRIVER_OK)) &&
	    !(vs->vs_status &
	    (VTCFG_STATUS_FEATURES_OK | VTCFG_STATUS_DRIVER_OK))) {
		vs->vs_negotiated_caps = vs->vs_driver_caps;
		NOTE("features %#llx of %#llx",
		    (unsigned long long)vs->vs_negotiated_caps,
		    (unsigned long long)vs->vs_vc->vc_hv_caps);
	}
	/* Only a reset clears bits. */
	vs->vs_status |= status;
	(*vs->vs_vc->vc_set_status)(vs, vs->vs_status);
}

static uint16_t
vi_vector(struct virtio_softc *vs, uint16_t v)
{
	return (v < pci_intr_vectors(vs->vs_pi) ? v : VIRTIO_MSI_NO_VECTOR);
}

static void
vi_common_write(struct virtio_softc *vs, size_t at, size_t size,
	uint64_t value)
{
	struct common c;
	struct vqueue_info *vq;
	int i;

	vi_common_get(vs, &c);
	memcpy((char *)&c + at, &value, size);
#define WROTE(field) (at < offsetof(struct common, field) + sizeof(c.field) && \
	at + size > offsetof(struct common, field))

	if (WROTE(device_feature_select))
		vs->vs_feature_sel[0] = c.device_feature_select;
	if (WROTE(driver_feature_select))
		vs->vs_feature_sel[1] = c.driver_feature_select;
	if (WROTE(driver_feature) && c.driver_feature_select < 2 &&
	    !(vs->vs_status &
	    (VTCFG_STATUS_FEATURES_OK | VTCFG_STATUS_DRIVER_OK))) {
		int shift = 32 * (int)c.driver_feature_select;

		vs->vs_driver_caps &= ~((uint64_t)UINT32_MAX << shift);
		vs->vs_driver_caps |= (uint64_t)c.driver_feature << shift;
	}
	if (WROTE(config_msix_vector))
		vs->vs_msix_cfg_idx = vi_vector(vs, c.config_msix_vector);
	if (WROTE(device_status))
		vi_set_status(vs, c.device_status);
	if (WROTE(queue_select))
		vs->vs_curq = c.queue_select;

	vq = vi_curq(vs);
	if (vq == NULL)
		return;
	if (WROTE(queue_msix_vector))
		vq->vq_msix_idx = vi_vector(vs, c.queue_msix_vector);
	if (vq_ring_ready(vq))
		return;
	if (WROTE(queue_size) && c.queue_size != 0 &&
	    (c.queue_size & (c.queue_size - 1)) == 0 &&
	    c.queue_size <= vq->vq_qsize_max)
		vq->vq_qsize = c.queue_size;
	for (i = 0; i < 3; i++)
		if (WROTE(queue[i]))
			vq->vq_gpa[i] = c.queue[i];
	if (WROTE(queue_enable) && c.queue_enable == 1) {
		int ok = vi_vq_enable(vq);

		NOTE("queue %d, size %d, at %#llx %#llx %#llx, vector %d: %s",
		    vq->vq_num, vq->vq_qsize,
		    (unsigned long long)vq->vq_gpa[0],
		    (unsigned long long)vq->vq_gpa[1],
		    (unsigned long long)vq->vq_gpa[2], (int16_t)vq->vq_msix_idx,
		    ok ? "enabled" : "bad address");
	}
}

uint64_t
vi_pci_read(UNUSED int vcpu, struct pci_devinst *pi, UNUSED int baridx,
	uint64_t offset, int size)
{
	struct virtio_softc *vs = pi->pi_arg;
	size_t at = offset & 0xfff, n = (size_t)size;
	uint64_t value = 0;
	struct common c;

	switch (offset - at) {
	case VI_BAR_COMMON:
		if (at >= sizeof(c))
			break;
		vi_common_get(vs, &c);
		memcpy(&value, (char *)&c + at, min(n, sizeof(c) - at));
		break;
	case VI_BAR_ISR:
		if (at == 0) {
			value = vs->vs_isr;
			vs->vs_isr = 0;
		}
		break;
	case VI_BAR_DEVICE:
		for (size_t i = 0; i < n && at + i < vs->vs_vc->vc_cfgsize; i++) {
			uint32_t byte = 0;

			(*vs->vs_vc->vc_cfgread)(vs, (int)(at + i), 1, &byte);
			value |= (uint64_t)(byte & 0xff) << 8 * i;
		}
		break;
	}
	return (value);
}

void
vi_pci_write(UNUSED int vcpu, struct pci_devinst *pi, UNUSED int baridx,
	uint64_t offset, int size, uint64_t value)
{
	struct virtio_softc *vs = pi->pi_arg;
	size_t at = offset & 0xfff, n = (size_t)size;

	switch (offset - at) {
	case VI_BAR_COMMON:
		if (at < sizeof(struct common))
			vi_common_write(vs, at,
			    min(n, sizeof(struct common) - at), value);
		break;
	case VI_BAR_NOTIFY:
		at /= VI_NOTIFY_MULTIPLIER;
		if (at < (size_t)vs->vs_vc->vc_nvq)
			(*vs->vs_queues[at].vq_notify)(vs, &vs->vs_queues[at]);
		break;
	}
}
