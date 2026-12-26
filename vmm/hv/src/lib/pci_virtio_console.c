/*-
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * Copyright (c) 2016 iXsystems Inc.
 * All rights reserved.
 *
 * This software was developed by Jakub Klama <jceel@FreeBSD.org>
 * under sponsorship from iXsystems Inc.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer
 *    in this position and unchanged.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 */

/*
 * virtio console, after bhyve's device of the same name (event numbers, queue
 * layout, one Unix socket per port), with one thread per device instead of
 * bhyve's event loop, and without its data loss.
 *
 *   -s N,virtio-console,NAME=PATH[,NAME=PATH...][,multiport]
 *
 * Host programs connect to the Unix socket at PATH, one at a time; a second
 * one is hung up on.  While nobody is connected the device keeps the last
 * HOLD_SIZE bytes from the guest for the next client and forgets older ones.
 * With a client connected nothing is lost in either direction: a slow side
 * makes the other wait.  A client that stops reading can so stop a guest whose
 * driver waits for the device, as Linux's hvc console does.
 *
 * Without "multiport" there is one port and VIRTIO_CONSOLE_F_MULTIPORT isn't
 * offered, which is all that Apple's own VMM offers macOS guests.  A plain
 * port has no notion of open or closed, so the guest can't tell whether a
 * client is there, and a client stays connected while the guest reboots.
 */

#include <sys/types.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/uio.h>
#include <sys/un.h>

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include <xhyve/pci_emul.h>
#include <xhyve/virtio.h>
#include <xhyve/xhyve.h>

#define	VTCON_RINGSZ	128
#define	VTCON_MAXSEGS	VTCON_RINGSZ
#define	VTCON_MAXPORTS	16
#define	VTCON_MAXQ	(VTCON_MAXPORTS * 2 + 2)

#define	VTCON_CTL_RXQ	2
#define	VTCON_CTL_TXQ	3

#define	VTCON_DEVICE_READY	0
#define	VTCON_DEVICE_ADD	1
#define	VTCON_PORT_READY	3
#define	VTCON_PORT_OPEN		6
#define	VTCON_PORT_NAME		7

#define	VTCON_F_MULTIPORT	(1 << 1)

#define	HOLD_SIZE	(64*1024)

/* How often to see whether a client that sends no more is still there, ms. */
#define	CLIENT_CHECK_INTERVAL	1000
#define	DRAIN_LIMIT		5000

struct pci_vtcon_config {
	uint16_t cols;
	uint16_t rows;
	uint32_t max_nr_ports;
	uint32_t emerg_wr;
} __packed;

struct pci_vtcon_control {
	uint32_t id;
	uint16_t event;
	uint16_t value;
} __packed;

struct pci_vtcon_port {
	char *name;
	struct vqueue_info *rxq;	/* host to guest */
	struct vqueue_info *txq;	/* guest to host */
	int listen_fd;
	int fd;				/* the client's, or -1 */
	int pollfd;			/* index in the poll set, or -1 */
	bool rd_ready, rd_eof;
	bool wr_ready;
	uint64_t next_waits;		/* the next client, since; or 0 */
	size_t tx_done;		/* bytes of the first chain already written */

	uint8_t *hold;
	size_t hold_head, hold_used;

	/* With MULTIPORT only. */
	bool guest_open;
	bool want_add, want_name, want_open;
};

/*
 * vsc_mtx is taken by virtio.c around register accesses and by vq_interrupt(),
 * io_mtx after it.  The thread holds io_mtx while it uses the queues and
 * raises interrupts after dropping it.
 */
struct pci_vtcon_softc {
	struct virtio_softc vsc_vs;
	struct virtio_consts vsc_consts;
	struct vqueue_info vsc_queues[VTCON_MAXQ];
	pthread_mutex_t vsc_mtx;
	struct pci_vtcon_config vsc_config;

	pthread_mutex_t io_mtx;
	bool driver_ok;
	bool multiport;		/* negotiated */
	bool broken;

	int kick_fd, wake_fd;
	bool kick_pending;

	pthread_t thread;
	int nr_ports;
	struct pci_vtcon_port ports[VTCON_MAXPORTS];
};

static int
set_nonblock(int fd)
{
	int flags = fcntl(fd, F_GETFL);

	return (flags < 0 ? -1 : fcntl(fd, F_SETFL, flags | O_NONBLOCK));
}

static int
setup_socket(int fd)
{
	int size = 256*1024;

	/* macOS's default is 8 KB; without more it is only slower. */
	(void)setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &size, sizeof(size));
	(void)setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, sizeof(size));
	return (set_nonblock(fd));
}

static void
kick(struct pci_vtcon_softc *sc)
{
	char c = 0;

	if (!__atomic_exchange_n(&sc->kick_pending, true, __ATOMIC_SEQ_CST))
		(void)!write(sc->kick_fd, &c, 1);
}

static int
vtcon_getchain(struct pci_vtcon_softc *sc, struct vqueue_info *vq,
	       uint16_t *idx, struct iovec *iov)
{
	int n;

	if (!vq_has_descs(vq))
		return (0);
	n = vq_getchain(vq, idx, iov, VTCON_MAXSEGS, NULL);
	if (n <= 0 || n > VTCON_MAXSEGS) {
		fprintf(stderr, "vtcon: bad queue %d, stopped until the guest "
			"resets the device\r\n", vq->vq_num);
		sc->broken = true;
		return (0);
	}
	return (n);
}

/* Clients */

/* POLLOUT alone: on macOS POLLHUP with POLLIN also means a half close. */
static bool
client_gone(struct pci_vtcon_port *port)
{
	struct pollfd p = { .fd = port->fd, .events = POLLOUT };

	return (poll(&p, 1, 0) == 1 &&
		(p.revents & (POLLHUP | POLLERR | POLLNVAL)));
}

static uint64_t
now_ms(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ((uint64_t)ts.tv_sec * 1000 + (uint64_t)ts.tv_nsec / 1000000);
}

static void
client_close(struct pci_vtcon_port *port)
{
	close(port->fd);
	port->fd = -1;
	port->next_waits = 0;
	port->want_open = true;
}

static void
client_accept(struct pci_vtcon_port *port)
{
	int fd, unread;

	/* What the last client sent before it left goes to the guest first. */
	if (port->fd >= 0 && client_gone(port)) {
		if (!port->rd_eof && ioctl(port->fd, FIONREAD, &unread) == 0 &&
		    unread > 0) {
			if (port->next_waits == 0)
				port->next_waits = now_ms();
			if (now_ms() - port->next_waits < DRAIN_LIMIT)
				return;
		}
		client_close(port);
	}
	while ((fd = accept(port->listen_fd, NULL, NULL)) >= 0) {
		if (port->fd >= 0 || setup_socket(fd) < 0) {
			close(fd);
			continue;
		}
		port->fd = fd;
		port->rd_ready = port->wr_ready = true;
		port->rd_eof = false;
		port->want_open = true;
	}
}

/* Guest to host */

static void
hold_add(struct pci_vtcon_port *port, const struct iovec *iov, int n)
{
	for (; n > 0; iov++, n--) {
		const uint8_t *p = iov->iov_base;
		size_t len = iov->iov_len;

		if (len > HOLD_SIZE) {
			p += len - HOLD_SIZE;
			len = HOLD_SIZE;
		}
		while (len > 0) {
			size_t tail = (port->hold_head + port->hold_used) %
				HOLD_SIZE;
			size_t c = min(len, HOLD_SIZE - tail);

			memcpy(port->hold + tail, p, c);
			p += c;
			len -= c;
			port->hold_used += c;
			if (port->hold_used > HOLD_SIZE) {
				port->hold_head = (port->hold_head +
				    port->hold_used - HOLD_SIZE) % HOLD_SIZE;
				port->hold_used = HOLD_SIZE;
			}
		}
	}
}

/* Bytes written; 0 if the client isn't ready or just went away. */
static size_t
client_write(struct pci_vtcon_port *port, const struct iovec *iov, int n)
{
	ssize_t done;

	do
		done = writev(port->fd, iov, n);
	while (done < 0 && errno == EINTR);
	if (done >= 0)
		return ((size_t)done);
	port->wr_ready = false;
	if (errno != EAGAIN)
		client_close(port);
	return (0);
}

static void
hold_flush(struct pci_vtcon_port *port)
{
	while (port->hold_used > 0 && port->fd >= 0 && port->wr_ready) {
		struct iovec iov = {
			.iov_base = port->hold + port->hold_head,
			.iov_len = min(port->hold_used,
				       HOLD_SIZE - port->hold_head),
		};
		size_t done = client_write(port, &iov, 1);

		port->hold_head = (port->hold_head + done) % HOLD_SIZE;
		port->hold_used -= done;
	}
}

static bool
port_tx(struct pci_vtcon_softc *sc, struct pci_vtcon_port *port)
{
	struct iovec iov_array[VTCON_MAXSEGS], *iov;
	bool worked = false;
	uint16_t idx;
	size_t left;
	int i, n;

	hold_flush(port);
	for (i = 0; i < VTCON_RINGSZ; i++) {
		if (port->fd >= 0 && !port->wr_ready)
			break;
		iov = iov_array;
		n = vtcon_getchain(sc, port->txq, &idx, iov);
		if (n == 0)
			break;
		worked = true;
		vq_iov_skip(&iov, &n, port->tx_done);
		left = vq_iov_total(iov, n);
		if (port->fd >= 0 && left > 0) {
			size_t done = client_write(port, iov, n);

			port->tx_done += done;
			if (done < left && port->fd >= 0) {
				vq_retchain(port->txq);
				continue;
			}
			vq_iov_skip(&iov, &n, done);
		}
		if (port->fd < 0)
			hold_add(port, iov, n);
		port->tx_done = 0;
		vq_relchain(port->txq, idx, 0);
	}
	return (worked);
}

/* Host to guest */

static bool
port_receives(const struct pci_vtcon_softc *sc,
	      const struct pci_vtcon_port *port)
{
	return (port->fd >= 0 && !port->rd_eof &&
		(!sc->multiport || port->guest_open));
}

static bool
port_rx(struct pci_vtcon_softc *sc, struct pci_vtcon_port *port)
{
	struct iovec iov[VTCON_MAXSEGS];
	bool worked = false;
	uint16_t idx;
	ssize_t len;
	size_t room;
	int i, n;

	for (i = 0; i < VTCON_RINGSZ && port_receives(sc, port) &&
	     port->rd_ready; i++) {
		n = vtcon_getchain(sc, port->rxq, &idx, iov);
		if (n == 0)
			break;
		room = vq_iov_total(iov, n);
		if (room == 0) {
			vq_relchain(port->rxq, idx, 0);
			worked = true;
			continue;
		}
		do
			len = readv(port->fd, iov, n);
		while (len < 0 && errno == EINTR);
		if (len <= 0) {
			vq_retchain(port->rxq);
			port->rd_ready = false;
			if (len < 0 && errno == EAGAIN)
				break;
			port->rd_eof = true;
			if (client_gone(port))
				client_close(port);
			break;
		}
		if ((size_t)len < room)
			port->rd_ready = false;
		vq_relchain(port->rxq, idx, (uint32_t)len);
		worked = true;
	}
	return (worked);
}

/* The control queues, with MULTIPORT */

static bool
ctl_send(struct pci_vtcon_softc *sc, struct pci_vtcon_port *port,
	 uint16_t event, uint16_t value, const char *name)
{
	struct vqueue_info *vq = &sc->vsc_queues[VTCON_CTL_RXQ];
	struct pci_vtcon_control msg[1 + 64 / sizeof(struct pci_vtcon_control)];
	struct iovec iov[VTCON_MAXSEGS];
	size_t len = sizeof(msg[0]);
	uint16_t idx;
	int n;

	msg[0] = (struct pci_vtcon_control) {
		.id = (uint32_t)(port - sc->ports),
		.event = event,
		.value = value,
	};
	if (name != NULL) {
		memcpy(&msg[1], name, strlen(name));
		len += strlen(name);
	}
	n = vtcon_getchain(sc, vq, &idx, iov);
	if (n == 0)
		return (false);
	len = min(len, vq_iov_total(iov, n));
	vq_iov_write(iov, msg, len);
	vq_relchain(vq, idx, (uint32_t)len);
	return (true);
}

static bool
ctl_rx(struct pci_vtcon_softc *sc)
{
	bool worked = false;
	int i;

	for (i = 0; i < sc->nr_ports; i++) {
		struct pci_vtcon_port *port = &sc->ports[i];

		if (port->want_add) {
			if (!ctl_send(sc, port, VTCON_DEVICE_ADD, 1, NULL))
				break;
			port->want_add = false;
			worked = true;
		}
		if (port->want_name) {
			if (!ctl_send(sc, port, VTCON_PORT_NAME, 1, port->name))
				break;
			port->want_name = false;
			/* The port exists for the guest from here on. */
			port->want_open = port->fd >= 0;
			worked = true;
		}
	}
	return (worked);
}

static bool
ctl_open(struct pci_vtcon_softc *sc)
{
	bool worked = false;
	int i;

	for (i = 0; i < sc->nr_ports; i++) {
		struct pci_vtcon_port *port = &sc->ports[i];

		if (!port->want_open || port->want_add || port->want_name)
			continue;
		if (!ctl_send(sc, port, VTCON_PORT_OPEN, port->fd >= 0, NULL))
			break;
		port->want_open = false;
		worked = true;
	}
	return (worked);
}

static bool
ctl_tx(struct pci_vtcon_softc *sc)
{
	struct vqueue_info *vq = &sc->vsc_queues[VTCON_CTL_TXQ];
	struct iovec iov[VTCON_MAXSEGS];
	struct pci_vtcon_control msg;
	bool worked = false;
	uint16_t idx;
	int i, n;

	while ((n = vtcon_getchain(sc, vq, &idx, iov)) > 0) {
		if (vq_iov_total(iov, n) >= sizeof(msg)) {
			vq_iov_read(iov, &msg, sizeof(msg));
			if (msg.event == VTCON_DEVICE_READY && msg.value == 1) {
				for (i = 0; i < sc->nr_ports; i++)
					sc->ports[i].want_add = true;
			} else if (msg.id < (uint32_t)sc->nr_ports) {
				struct pci_vtcon_port *port =
					&sc->ports[msg.id];

				if (msg.event == VTCON_PORT_READY) {
					port->want_name = msg.value == 1;
					port->guest_open = false;
				} else if (msg.event == VTCON_PORT_OPEN)
					port->guest_open = msg.value != 0;
			}
		}
		vq_relchain(vq, idx, 0);
		worked = true;
	}
	return (worked);
}

/* The thread */

static int
build_poll_set(struct pci_vtcon_softc *sc, struct pollfd *p)
{
	int i, n = 0;

	p[n++] = (struct pollfd) { .fd = sc->wake_fd, .events = POLLIN };
	for (i = 0; i < sc->nr_ports; i++)
		p[n++] = (struct pollfd) {
			.fd = sc->ports[i].next_waits ? -1 :
				sc->ports[i].listen_fd,
			.events = POLLIN };

	/* A closed socket is always ready, so list only what has a use. */
	for (i = 0; i < sc->nr_ports; i++) {
		struct pci_vtcon_port *port = &sc->ports[i];
		short events = 0;

		port->pollfd = -1;
		if (port_receives(sc, port) && !port->rd_ready)
			events |= POLLIN;
		if (port->fd >= 0 && !port->wr_ready)
			events |= POLLOUT;
		if (events != 0) {
			port->pollfd = n;
			p[n++] = (struct pollfd) { .fd = port->fd,
						   .events = events };
		}
	}
	return (n);
}

static void
handle_poll_set(struct pci_vtcon_softc *sc, const struct pollfd *p)
{
	char drain[16];
	int i;

	if (p[0].revents != 0) {
		(void)!read(sc->wake_fd, drain, sizeof(drain));
		__atomic_store_n(&sc->kick_pending, false, __ATOMIC_SEQ_CST);
	}
	for (i = 0; i < sc->nr_ports; i++) {
		struct pci_vtcon_port *port = &sc->ports[i];

		if (port->pollfd >= 0 && p[port->pollfd].revents != 0) {
			if (p[port->pollfd].events & POLLIN)
				port->rd_ready = true;
			if (p[port->pollfd].events & POLLOUT)
				port->wr_ready = true;
		}
		if (p[1 + i].revents != 0 || port->next_waits != 0)
			client_accept(port);
	}
}

/* True if the guest added something while its notifications were off. */
static bool
enable_kicks(struct pci_vtcon_softc *sc)
{
	struct pci_vtcon_port *port;
	bool more = false;
	int i;

	for (i = 0; i < sc->nr_ports; i++) {
		port = &sc->ports[i];
		if (vq_ring_ready(port->txq) &&
		    (port->fd < 0 || port->wr_ready)) {
			vq_kick_enable(port->txq);
			more |= vq_has_descs(port->txq);
		}
		if (vq_ring_ready(port->rxq) && port_receives(sc, port) &&
		    port->rd_ready) {
			vq_kick_enable(port->rxq);
			more |= vq_has_descs(port->rxq);
		}
	}
	/* The control queues are never told to stop notifying. */
	return (more);
}

static void
disable_kicks(struct pci_vtcon_softc *sc)
{
	int i;

	for (i = 0; i < sc->nr_ports; i++) {
		if (vq_ring_ready(sc->ports[i].txq))
			vq_kick_disable(sc->ports[i].txq);
		if (vq_ring_ready(sc->ports[i].rxq))
			vq_kick_disable(sc->ports[i].rxq);
	}
}

static void *
pci_vtcon_thread(void *arg)
{
	struct pci_vtcon_softc *sc = arg;
	struct pollfd p[1 + 2 * VTCON_MAXPORTS];
	bool busy = false;

#ifdef __APPLE__
	pthread_setname_np("vtcon");
#endif
	for (;;) {
		uint64_t intr = 0;
		int i, nfds, timeout = busy ? 0 : -1;

		pthread_mutex_lock(&sc->io_mtx);
		nfds = build_poll_set(sc, p);
		pthread_mutex_unlock(&sc->io_mtx);
		for (i = 0; i < sc->nr_ports; i++)
			if (((sc->ports[i].fd >= 0 && sc->ports[i].rd_eof) ||
			     sc->ports[i].next_waits != 0) && !busy)
				timeout = CLIENT_CHECK_INTERVAL;
		if (poll(p, (nfds_t)nfds, timeout) < 0) {
			if (errno != EINTR && errno != EAGAIN) {
				perror("vtcon: poll");
				abort();
			}
			continue;
		}

		pthread_mutex_lock(&sc->io_mtx);
		handle_poll_set(sc, p);
		busy = false;
		if (sc->driver_ok && !sc->broken) {
			if (sc->multiport) {
				busy |= ctl_tx(sc);
				busy |= ctl_rx(sc);
			}
			for (i = 0; i < sc->nr_ports && !sc->broken; i++) {
				busy |= port_tx(sc, &sc->ports[i]);
				busy |= port_rx(sc, &sc->ports[i]);
			}
			if (sc->multiport)
				busy |= ctl_open(sc);
			for (i = 0; i < sc->vsc_consts.vc_nvq; i++)
				if (vq_ring_ready(&sc->vsc_queues[i]) &&
				    vq_endchains_need_intr(&sc->vsc_queues[i], 1))
					intr |= 1ull << i;
			if (busy)
				disable_kicks(sc);
			else
				busy = enable_kicks(sc);
		} else {
			for (i = 0; i < sc->nr_ports; i++)
				hold_flush(&sc->ports[i]);
		}
		for (i = 0; i < sc->nr_ports; i++)
			if (sc->ports[i].fd >= 0 && sc->ports[i].rd_eof &&
			    client_gone(&sc->ports[i])) {
				client_close(&sc->ports[i]);
				busy = true;
			}
		pthread_mutex_unlock(&sc->io_mtx);

		for (i = 0; intr != 0; i++, intr >>= 1) {
			if (!(intr & 1))
				continue;
			vq_interrupt(&sc->vsc_vs, &sc->vsc_queues[i]);
			/* Without MSI-X all queues share one interrupt. */
			if (!pci_msix_enabled(sc->vsc_vs.vs_pi))
				break;
		}
	}
	return (NULL);
}

/* Called by virtio.c on a virtual CPU's thread, with vsc_mtx held */

static void
pci_vtcon_reset(void *vsc)
{
	struct pci_vtcon_softc *sc = vsc;
	int i;

	pthread_mutex_lock(&sc->io_mtx);
	vi_reset_dev(&sc->vsc_vs);
	sc->driver_ok = false;
	sc->multiport = false;
	sc->broken = false;
	for (i = 0; i < sc->nr_ports; i++) {
		struct pci_vtcon_port *port = &sc->ports[i];

		port->tx_done = 0;
		port->guest_open = false;
		port->want_add = port->want_name = false;
	}
	pthread_mutex_unlock(&sc->io_mtx);
	kick(sc);
}

static void
check_driver(struct pci_vtcon_softc *sc)
{
	if (sc->driver_ok || !(sc->vsc_vs.vs_status & VTCFG_STATUS_DRIVER_OK))
		return;
	pthread_mutex_lock(&sc->io_mtx);
	sc->multiport = sc->vsc_vs.vs_negotiated_caps & VTCON_F_MULTIPORT;
	sc->driver_ok = true;
	pthread_mutex_unlock(&sc->io_mtx);
}

static void
pci_vtcon_set_status(void *vsc, UNUSED uint8_t status)
{
	check_driver(vsc);
	kick(vsc);
}

static void
pci_vtcon_notify(void *vsc, UNUSED struct vqueue_info *vq)
{
	kick(vsc);
}

static int
pci_vtcon_cfgread(void *vsc, int offset, int size, uint32_t *retval)
{
	struct pci_vtcon_softc *sc = vsc;

	memcpy(retval, (uint8_t *)&sc->vsc_config + offset, (size_t)size);
	return (0);
}

static int
pci_vtcon_cfgwrite(UNUSED void *vsc, UNUSED int offset, UNUSED int size,
	UNUSED uint32_t val)
{
	return (0);
}

static struct virtio_consts vtcon_vi_consts = {
	.vc_name = "vtcon",
	.vc_cfgsize = sizeof(struct pci_vtcon_config),
	.vc_reset = pci_vtcon_reset,
	.vc_qnotify = pci_vtcon_notify,
	.vc_cfgread = pci_vtcon_cfgread,
	.vc_cfgwrite = pci_vtcon_cfgwrite,
	.vc_set_status = pci_vtcon_set_status,
};

/* Set up */

static int
port_add(struct pci_vtcon_softc *sc, const char *name, const char *path)
{
	struct pci_vtcon_port *port;
	struct sockaddr_un un;
	int fd, q;

	if (sc->nr_ports == VTCON_MAXPORTS) {
		fprintf(stderr, "vtcon: more than %d ports\n", VTCON_MAXPORTS);
		return (-1);
	}
	memset(&un, 0, sizeof(un));
	un.sun_family = AF_UNIX;
	if (strlen(name) > 64 || strlen(path) >= sizeof(un.sun_path)) {
		fprintf(stderr, "vtcon: name or path too long: %s=%s\n",
			name, path);
		return (-1);
	}
	strcpy(un.sun_path, path);

	fd = socket(AF_UNIX, SOCK_STREAM, 0);
	if (fd < 0 || (unlink(path) < 0 && errno != ENOENT) ||
	    bind(fd, (struct sockaddr *)&un, sizeof(un)) < 0 ||
	    listen(fd, 4) < 0 || set_nonblock(fd) < 0) {
		fprintf(stderr, "vtcon: %s: %s\n", path, strerror(errno));
		if (fd >= 0)
			close(fd);
		return (-1);
	}

	q = sc->nr_ports == 0 ? 0 : 2 * sc->nr_ports + 2;
	port = &sc->ports[sc->nr_ports++];
	port->name = strdup(name);
	port->hold = malloc(HOLD_SIZE);
	port->rxq = &sc->vsc_queues[q];
	port->txq = &sc->vsc_queues[q + 1];
	port->listen_fd = fd;
	port->fd = -1;
	port->pollfd = -1;
	return (port->name == NULL || port->hold == NULL ? -1 : 0);
}

static int
pci_vtcon_init(struct pci_devinst *pi, char *opts)
{
	struct pci_vtcon_softc *sc;
	bool multiport = false;
	char *opt, *path;
	int i, pipefds[2];

	sc = calloc(1, sizeof(*sc));
	if (sc == NULL)
		return (1);
	while ((opt = strsep(&opts, ",")) != NULL) {
		if (strcmp(opt, "multiport") == 0) {
			multiport = true;
			continue;
		}
		path = strchr(opt, '=');
		if (path == NULL || path == opt || path[1] == '\0') {
			fprintf(stderr, "vtcon: \"%s\" is not NAME=PATH\n", opt);
			return (1);
		}
		*path++ = '\0';
		if (port_add(sc, opt, path) < 0)
			return (1);
	}
	if (sc->nr_ports == 0 || (sc->nr_ports > 1 && !multiport)) {
		fprintf(stderr, "vtcon: needs one NAME=PATH, or several with "
			"multiport\n");
		return (1);
	}

	pthread_mutex_init(&sc->vsc_mtx, NULL);
	pthread_mutex_init(&sc->io_mtx, NULL);

	sc->vsc_config.cols = 80;
	sc->vsc_config.rows = 25;
	sc->vsc_config.max_nr_ports = (uint32_t)sc->nr_ports;

	sc->vsc_consts = vtcon_vi_consts;
	sc->vsc_consts.vc_nvq = multiport ? 2 * sc->nr_ports + 2 : 2;
	sc->vsc_consts.vc_hv_caps = multiport ? VTCON_F_MULTIPORT : 0;
	vi_softc_linkup(&sc->vsc_vs, &sc->vsc_consts, sc, pi, sc->vsc_queues);
	sc->vsc_vs.vs_mtx = &sc->vsc_mtx;
	for (i = 0; i < sc->vsc_consts.vc_nvq; i++)
		sc->vsc_queues[i].vq_qsize = VTCON_RINGSZ;

	pci_set_cfgdata16(pi, PCIR_DEVICE, VIRTIO_DEV_CONSOLE);
	pci_set_cfgdata16(pi, PCIR_VENDOR, VIRTIO_VENDOR);
	pci_set_cfgdata8(pi, PCIR_CLASS, PCIC_SIMPLECOMM);
	pci_set_cfgdata16(pi, PCIR_SUBDEV_0, VIRTIO_TYPE_CONSOLE);
	pci_set_cfgdata16(pi, PCIR_SUBVEND_0, VIRTIO_VENDOR);

	/* No MSI-X, for macOS guests: see virtio.h. */
	if (vi_intr_init(&sc->vsc_vs, 1, 0))
		return (1);
	vi_set_io_bar(&sc->vsc_vs, 0);
	sc->vsc_vs.vs_flags |= VIRTIO_CFG_AT_20;

	if (pipe(pipefds) < 0)
		return (1);
	sc->wake_fd = pipefds[0];
	sc->kick_fd = pipefds[1];
	if (set_nonblock(sc->wake_fd) < 0 || set_nonblock(sc->kick_fd) < 0)
		return (1);
	if (pthread_create(&sc->thread, NULL, pci_vtcon_thread, sc))
		return (1);
	return (0);
}

static struct pci_devemu pci_de_vcon = {
	.pe_emu =	"virtio-console",
	.pe_init =	pci_vtcon_init,
	.pe_barwrite =	vi_pci_write,
	.pe_barread =	vi_pci_read,
};
PCI_EMUL_SET(pci_de_vcon);
