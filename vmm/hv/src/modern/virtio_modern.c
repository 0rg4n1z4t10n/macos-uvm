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

/* The transport of virtio 1.0, for builds with UVM_VIRTIO_MODERN (Apple silicon's VMM). The queues are in ../lib/virtio_ring.c. */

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
	if (vs->vs_vc->vc_set_status != NULL)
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
		if (at < (size_t)vs->vs_vc->vc_nvq) {
			struct vqueue_info *vq = &vs->vs_queues[at];

			if (vq->vq_notify != NULL)
				(*vq->vq_notify)(vs, vq);
			else
				(*vs->vs_vc->vc_qnotify)(vs, vq);
		}
		break;
	}
}
