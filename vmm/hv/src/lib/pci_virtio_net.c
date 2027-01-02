/*-
 * Copyright (c) 2011 NetApp, Inc.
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
 * THIS SOFTWARE IS PROVIDED BY NETAPP, INC ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED.  IN NO EVENT SHALL NETAPP, INC OR CONTRIBUTORS BE LIABLE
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

/*
 * The virtio network card of both VMMs. Its frames go to a tap device, to a datagram socket that takes one Ethernet frame
 * per datagram (net_unixgram.c), or to another backend (virtio_net.h: vmnet). A frame waits in the host until the guest has
 * room for it; before the guest's driver is there it is dropped. Everything below vsc_mtx is done with it held, except the
 * reads and writes that may take a while.
 */

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/uio.h>
#include <unistd.h>
#include <xhyve/support/misc.h>
#include <xhyve/support/linker_set.h>
#include <xhyve/support/md5.h>
#include <xhyve/xhyve.h>
#include <xhyve/pci_emul.h>
#include <xhyve/virtio.h>
#include <xhyve/virtio_net.h>
#include <xhyve/net_unixgram.h>
#include <xhyve/uvm_target.h>

#define VTNET_RINGSZ	UVM_NET_QUEUE
#define VTNET_MAXSEGS	32
#define FRAME_MIN	60
#define FRAME_MAX	1522

#define VIRTIO_NET_F_MAC	(1 << 5)	/* host supplies MAC */
#define VIRTIO_NET_F_MRG_RXBUF	(1 << 15)	/* host can merge RX buffers */
#define VIRTIO_NET_F_STATUS	(1 << 16)	/* config status field available */

#define VTNET_RXQ	0
#define VTNET_TXQ	1
#define VTNET_QUEUES	2

struct virtio_net_config {
	uint8_t mac[6];
	uint16_t status;
	/* Apple's driver on ARM reads more than it uses, and gets nothing at all from a shorter area. */
	uint8_t unused[56];
} __packed;

struct pci_vtnet_softc {
	struct virtio_softc vsc_vs;
	struct vqueue_info vsc_queues[VTNET_QUEUES];
	pthread_mutex_t vsc_mtx;
	pthread_cond_t vsc_room;	/* the guest gave receive buffers, or the queue went away */
	pthread_cond_t vsc_kick;	/* the guest has frames to send */
	pthread_cond_t vsc_idle;	/* vsc_sending became 0 */
	int vsc_sending;		/* frames being written without the lock */
	struct pci_vtnet_backend vsc_be;	/* fd -1 until the switch answers; what the guest sends waits in its queue */
	const char *vsc_server;		/* the switch that is still awaited */
	bool vsc_mac_awaited;		/* the backend has yet to tell it */
	struct virtio_net_config vsc_config;
};

static void pci_vtnet_reset(void *);
static int pci_vtnet_cfgread(void *, int, int, uint32_t *);
static int pci_vtnet_cfgwrite(void *, int, int, uint32_t);
static void pci_vtnet_set_status(void *, uint8_t);

static struct virtio_consts vtnet_vi_consts = {
	.vc_name = "vtnet",
	.vc_nvq = VTNET_QUEUES,
	.vc_cfgsize = sizeof(struct virtio_net_config),
	.vc_reset = pci_vtnet_reset,
	.vc_cfgread = pci_vtnet_cfgread,
	.vc_cfgwrite = pci_vtnet_cfgwrite,
	.vc_hv_caps = UVM_NET_FEATURES,
	.vc_set_status = pci_vtnet_set_status,
};

/* The header before each frame: 10 bytes, and 2 more with merged buffers or a virtio 1.0 driver. */
static size_t
pci_vtnet_hdrlen(struct pci_vtnet_softc *sc)
{
	uint64_t caps = sc->vsc_vs.vs_negotiated_caps;

	return ((caps & (VIRTIO_NET_F_MRG_RXBUF | VIRTIO_F_VERSION_1)) ? 12 : 10);
}

static void
pci_vtnet_reset(void *vsc)
{
	struct pci_vtnet_softc *sc = vsc;

	sc->vsc_queues[VTNET_RXQ].vq_flags = 0;
	sc->vsc_queues[VTNET_TXQ].vq_flags = 0;
	/* Once this returns the guest may use the buffers for anything. */
	while (sc->vsc_sending > 0)
		pthread_cond_wait(&sc->vsc_idle, &sc->vsc_mtx);
	vi_reset_dev(&sc->vsc_vs);
	pthread_cond_signal(&sc->vsc_room);
}

/* The backend of a file descriptor. */
static ssize_t
pci_vtnet_fd_read(void *arg, struct iovec *iov, int n)
{
	return (readv((int)(intptr_t)arg, iov, n));
}

static void
pci_vtnet_fd_write(void *arg, struct iovec *iov, int n)
{
	for (int i = 0; i < 40; i++) {
		if (writev((int)(intptr_t)arg, iov, n) >= 0 || (errno != ENOBUFS && errno != EAGAIN && errno != EINTR))
			return;
		usleep(50);
	}
}

static void
pci_vtnet_fd_set(struct pci_vtnet_backend *be, int fd)
{
	if (fd >= 0)
		fcntl(fd, F_SETFL, O_NONBLOCK);
	*be = (struct pci_vtnet_backend){ .fd = fd, .read = pci_vtnet_fd_read, .write = pci_vtnet_fd_write,
	    .arg = (void *)(intptr_t)fd };
}

/* Sends what the guest has queued. Called with the lock held, which it drops around each write. */
static void
pci_vtnet_drain(struct pci_vtnet_softc *sc)
{
	static uint8_t pad[FRAME_MIN];
	struct vqueue_info *vq = &sc->vsc_queues[VTNET_TXQ];

	while (sc->vsc_be.fd >= 0 && vq_has_descs(vq)) {
		struct iovec all[VTNET_MAXSEGS + 1], *iov = all;
		uint16_t idx;
		size_t len;
		int n = vq_getchain(vq, &idx, all, VTNET_MAXSEGS, NULL);

		if (n < 1 || n > VTNET_MAXSEGS) {
			vq_disable(vq);
			return;
		}
		vq_iov_skip(&iov, &n, pci_vtnet_hdrlen(sc));
		len = vq_iov_total(iov, n);
		if (len > 0) {
			if (len < FRAME_MIN) {
				iov[n].iov_base = pad;
				iov[n++].iov_len = FRAME_MIN - len;
			}
			sc->vsc_sending++;
			pthread_mutex_unlock(&sc->vsc_mtx);
			sc->vsc_be.write(sc->vsc_be.arg, iov, n);
			pthread_mutex_lock(&sc->vsc_mtx);
			if (--sc->vsc_sending == 0)
				pthread_cond_broadcast(&sc->vsc_idle);
		}
		if (vq_ring_ready(vq))
			vq_relchain(vq, idx, 0);
	}
}

#if UVM_NET_TX_THREAD
/* A thread of its own, so that the guest's processor goes on while frames are written. */
static void *
pci_vtnet_tx_thread(void *vsc)
{
	struct pci_vtnet_softc *sc = vsc;
	struct vqueue_info *vq = &sc->vsc_queues[VTNET_TXQ];

	uvm_device_thread();
	pthread_mutex_lock(&sc->vsc_mtx);
	for (;;) {
		while (sc->vsc_be.fd < 0 || !vq_has_descs(vq)) {
			if (vq_ring_ready(vq)) {
				vq_kick_enable(vq);
				if (sc->vsc_be.fd >= 0 && vq_has_descs(vq))
					break;
			}
			pthread_cond_wait(&sc->vsc_kick, &sc->vsc_mtx);
		}
		vq_kick_disable(vq);
		pci_vtnet_drain(sc);
		if (vq_ring_ready(vq) && vq_endchains_need_intr(vq, 1)) {
			pthread_mutex_unlock(&sc->vsc_mtx);
			vq_interrupt(&sc->vsc_vs, vq);
			pthread_mutex_lock(&sc->vsc_mtx);
		}
	}
	return (NULL);
}
#endif

static void
pci_vtnet_ping_txq(void *vsc, UNUSED struct vqueue_info *vq)
{
	struct pci_vtnet_softc *sc = vsc;

#if UVM_NET_TX_THREAD
	pthread_cond_signal(&sc->vsc_kick);
#else
	pci_vtnet_drain(sc);
	if (vq_ring_ready(vq))
		vq_endchains_locked(vq, 0);
#endif
}

static void
pci_vtnet_ping_rxq(void *vsc, UNUSED struct vqueue_info *vq)
{
	struct pci_vtnet_softc *sc = vsc;

	pthread_cond_signal(&sc->vsc_room);
}

/* The driver of macOS 11 to 15.0 hands over its first receive buffers before DRIVER_OK, without a notify. */
static void
pci_vtnet_set_status(void *vsc, UNUSED uint8_t status)
{
	struct pci_vtnet_softc *sc = vsc;

	pthread_cond_signal(&sc->vsc_room);
}

static void
pci_vtnet_connect(struct pci_vtnet_softc *sc)
{
	int fd;

	for (int i = 0; (fd = net_unixgram_try(sc->vsc_server)) < 0; i++)
		usleep(i < 5000 ? 1000 : 100000);
	pthread_mutex_lock(&sc->vsc_mtx);
	pci_vtnet_fd_set(&sc->vsc_be, fd);
	pthread_cond_signal(&sc->vsc_kick);
#if !UVM_NET_TX_THREAD
	if (vq_ring_ready(&sc->vsc_queues[VTNET_TXQ])) {
		pci_vtnet_drain(sc);
		if (vq_ring_ready(&sc->vsc_queues[VTNET_TXQ]) && vq_endchains_need_intr(&sc->vsc_queues[VTNET_TXQ], 0)) {
			pthread_mutex_unlock(&sc->vsc_mtx);
			vq_interrupt(&sc->vsc_vs, &sc->vsc_queues[VTNET_TXQ]);
			return;
		}
	}
#endif
	pthread_mutex_unlock(&sc->vsc_mtx);
}

static void *
pci_vtnet_rx_thread(void *vsc)
{
	struct pci_vtnet_softc *sc = vsc;
	struct vqueue_info *vq = &sc->vsc_queues[VTNET_RXQ];
	uint8_t unwanted[FRAME_MAX];

#ifdef __APPLE__
	pthread_setname_np("net:rx");
#endif
	uvm_device_thread();
	if (sc->vsc_be.fd < 0)
		pci_vtnet_connect(sc);
	if (sc->vsc_be.wait != NULL)
		sc->vsc_be.wait(sc->vsc_be.arg, NULL);
	for (;;) {
		struct pollfd p = { .fd = sc->vsc_be.fd, .events = POLLIN };
		bool interrupt = false, filled = false;

		if (poll(&p, 1, -1) < 0 && errno != EINTR)
			break;
		pthread_mutex_lock(&sc->vsc_mtx);
		for (;;) {
			struct iovec all[VTNET_MAXSEGS], *iov = all;
			uint8_t header[12] = { 0 };
			size_t hdrlen;
			uint16_t idx;
			ssize_t got;
			int n;

			if (!vq_ring_ready(vq) || !(sc->vsc_vs.vs_status & VTCFG_STATUS_DRIVER_OK)) {
				struct iovec drop = { unwanted, sizeof(unwanted) };

				if (sc->vsc_be.read(sc->vsc_be.arg, &drop, 1) <= 0)
					break;
				continue;
			}
			if (!vq_has_descs(vq)) {
				vq_kick_enable(vq);
				if (vq_has_descs(vq))
					continue;
				/* Once for the buffers that were filled (NOTIFY_ON_EMPTY): with none, the frame waits here for the guest. */
				if (vq_endchains_need_intr(vq, filled)) {
					interrupt = true;
					break;
				}
				pthread_cond_wait(&sc->vsc_room, &sc->vsc_mtx);
				continue;
			}
			vq_kick_disable(vq);
			hdrlen = pci_vtnet_hdrlen(sc);
			n = vq_getchain(vq, &idx, all, VTNET_MAXSEGS, NULL);
			if (n < 1 || n > VTNET_MAXSEGS || vq_iov_total(all, n) <= hdrlen) {
				vq_disable(vq);
				break;
			}
			if (hdrlen == 12)
				header[10] = 1;	/* the number of buffers */
			vq_iov_write(all, header, hdrlen);
			vq_iov_skip(&iov, &n, hdrlen);
			got = sc->vsc_be.read(sc->vsc_be.arg, iov, n);
			if (got <= 0) {
				struct iovec drop = { unwanted, sizeof(unwanted) };

				vq_retchain(vq);
				/* A buffer too small for any frame (vmnet): drop one, so that the next frame can come. */
				if (got == -2 && sc->vsc_be.read(sc->vsc_be.arg, &drop, 1) > 0)
					continue;
				break;
			}
			vq_relchain(vq, idx, (uint32_t)(hdrlen + (size_t)got));
			filled = true;
		}
		if (!interrupt && vq_ring_ready(vq))
			interrupt = vq_endchains_need_intr(vq, 0);
		pthread_mutex_unlock(&sc->vsc_mtx);
		if (interrupt)
			vq_interrupt(&sc->vsc_vs, vq);
	}
	return (NULL);
}

/* The guest's first look at the device's configuration waits for the address. Called with the lock held. */
static void
pci_vtnet_mac_wait(struct pci_vtnet_softc *sc)
{
	if (!sc->vsc_mac_awaited)
		return;
	sc->vsc_be.wait(sc->vsc_be.arg, sc->vsc_config.mac);
	sc->vsc_mac_awaited = false;
}

static int
pci_vtnet_cfgread(void *vsc, int offset, int size, uint32_t *retval)
{
	struct pci_vtnet_softc *sc = vsc;

	pci_vtnet_mac_wait(sc);
	memcpy(retval, (uint8_t *)&sc->vsc_config + offset, size);
	return (0);
}

static int
pci_vtnet_cfgwrite(void *vsc, int offset, int size, uint32_t value)
{
	struct pci_vtnet_softc *sc = vsc;

	pci_vtnet_mac_wait(sc);
	/* The driver is allowed to change the MAC address. */
	if (offset + size <= 6)
		memcpy(&sc->vsc_config.mac[offset], &value, size);
	return (0);
}

static int
pci_vtnet_new(struct pci_devinst *pi, const struct pci_vtnet_backend *be, const char *server, const uint8_t mac[6])
{
	struct pci_vtnet_softc *sc = calloc(1, sizeof(struct pci_vtnet_softc));
	pthread_t rx, tx;

	if (sc == NULL)
		return (1);
	pthread_mutex_init(&sc->vsc_mtx, NULL);
	pthread_cond_init(&sc->vsc_room, NULL);
	pthread_cond_init(&sc->vsc_kick, NULL);
	pthread_cond_init(&sc->vsc_idle, NULL);
	vi_softc_linkup(&sc->vsc_vs, &vtnet_vi_consts, sc, pi, sc->vsc_queues);
	sc->vsc_vs.vs_mtx = &sc->vsc_mtx;
	sc->vsc_queues[VTNET_RXQ].vq_qsize = VTNET_RINGSZ;
	sc->vsc_queues[VTNET_RXQ].vq_notify = pci_vtnet_ping_rxq;
	sc->vsc_queues[VTNET_TXQ].vq_qsize = VTNET_RINGSZ;
	sc->vsc_queues[VTNET_TXQ].vq_notify = pci_vtnet_ping_txq;

	sc->vsc_be = *be;
	sc->vsc_server = server != NULL ? strdup(server) : NULL;
	sc->vsc_mac_awaited = be->wait != NULL;
	memcpy(sc->vsc_config.mac, mac, 6);
	sc->vsc_config.status = be->fd >= 0 || server != NULL;

	pci_set_cfgdata16(pi, PCIR_DEVICE, VIRTIO_DEV_NET);
	pci_set_cfgdata16(pi, PCIR_VENDOR, VIRTIO_VENDOR);
	pci_set_cfgdata8(pi, PCIR_CLASS, PCIC_NETWORK);
	pci_set_cfgdata16(pi, PCIR_SUBDEV_0, VIRTIO_TYPE_NET);
	pci_set_cfgdata16(pi, PCIR_SUBVEND_0, VIRTIO_VENDOR);

	/* use BAR 1 to map MSI-X table and PBA, if we're using MSI-X */
	if (vi_intr_init(&sc->vsc_vs, 1, fbsdrun_virtio_msix()))
		return (1);
	/* use BAR 0 to map config regs in IO space */
	vi_set_io_bar(&sc->vsc_vs, 0);

	if ((sc->vsc_config.status && pthread_create(&rx, NULL, pci_vtnet_rx_thread, sc) != 0))
		return (1);
#if UVM_NET_TX_THREAD
	if (pthread_create(&tx, NULL, pci_vtnet_tx_thread, sc) != 0)
		return (1);
#else
	(void)tx;
#endif
	return (0);
}

int
pci_vtnet_attach(struct pci_devinst *pi, const struct pci_vtnet_backend *backend, const uint8_t mac[6])
{
	return (pci_vtnet_new(pi, backend, NULL, mac));
}

int
pci_vtnet_start(struct pci_devinst *pi, int fd, const char *server, const uint8_t mac[6])
{
	struct pci_vtnet_backend be;

	pci_vtnet_fd_set(&be, fd);
	return (pci_vtnet_new(pi, &be, server, mac));
}

/* virtio-tap,NAME[,mac=ADDRESS] for /dev/NAME, or virtio-tap,unixgram=SERVER[,mac=ADDRESS] */
static int
pci_vtnet_init(struct pci_devinst *pi, char *opts)
{
	uint8_t mac[6], digest[16];
	char *copy, *rest, *name;
	int fd = -1, ret;
	MD5_CTX mdctx;
	char seed[80];

	/* The default address is NetApp's 00-a0-98, followed by a hash of the slot and the VM's name. */
	snprintf(seed, sizeof(seed), "%d-%d-%s", pi->pi_slot, pi->pi_func, uvm_vm_name());
	MD5Init(&mdctx);
	MD5Update(&mdctx, seed, (unsigned int)strlen(seed));
	MD5Final(digest, &mdctx);
	memcpy(mac, (const uint8_t[]){ 0x00, 0xa0, 0x98, digest[0], digest[1], digest[2] }, 6);

	if (opts == NULL || (copy = rest = strdup(opts)) == NULL)
		return (1);
	name = strsep(&rest, ",");
	if (rest != NULL && strncmp(rest, "mac=", 4) == 0) {
		uint8_t given[6];
		char after;
		static const uint8_t zero[6];

		if (sscanf(rest + 4, "%hhx:%hhx:%hhx:%hhx:%hhx:%hhx%c", &given[0], &given[1], &given[2], &given[3],
		    &given[4], &given[5], &after) != 6 || (given[0] & 0x01) || memcmp(given, zero, 6) == 0) {
			fprintf(stderr, "Invalid MAC %s\n", rest + 4);
			free(copy);
			return (1);
		}
		memcpy(mac, given, 6);
	}
	if (strncmp(name, "unixgram=", 9) == 0) {
		fd = net_unixgram_open(name + 9);
	} else {
		char path[80];

		snprintf(path, sizeof(path), "/dev/%s", name);
		fd = open(path, O_RDWR);
	}
	if (fd < 0)
		printf("open of tap device %s failed\n", name);
	ret = pci_vtnet_start(pi, fd, NULL, mac);
	free(copy);
	return (ret);
}

static struct pci_devemu pci_de_vnet_tap = {
	.pe_emu = 	"virtio-tap",
	.pe_init =	pci_vtnet_init,
	.pe_barwrite =	vi_pci_write,
	.pe_barread =	vi_pci_read
};
PCI_EMUL_SET(pci_de_vnet_tap);
