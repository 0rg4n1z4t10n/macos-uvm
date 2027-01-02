/*-
 * Copyright (c) 2016 Docker, Inc.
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
 * virtio vsock emulation based on v4 specification
 *    http://markmail.org/message/porhou5zv3wqjz6h
 * Tested against the Linux implementation at
 *    git@github.com:stefanha/linux.git#vsock @ 563d2a770dfa
 * Backported to v4.1.19:
 *    git cherry-pick -x 11aa9c2 f6a835b 4ef7ea9 8566b86 \
 *                       ea3803c a9f9df1 1bb5b77 0c734eb \
 *                       139bbcd 563d2a7
 */

/*
 * One thread does all the work: it polls the host's Unix sockets, reads the
 * guest's TX queue and fills the guest's RX queue.  A virtual CPU only kicks
 * it (through a pipe) or, for a status change, takes io_mtx, which the thread
 * holds while it touches the queues.
 *
 * Lock order: vssc_mtx (taken by virtio.c around register accesses and by
 * vq_interrupt()), then io_mtx.  The thread therefore raises interrupts only
 * after it has dropped io_mtx.  Connections belong to the thread alone.
 *
 * Host programs reach the guest in two ways:
 *   PATH/connect           write "CCCCCCCC.PPPPPPPP\n" (hexadecimal cid and
 *                          port), then use the socket as the connection
 *   PATH/CCCCCCCC.PPPPPPPP for the ports given in guest_forwards
 * and listen on PATH/00000002.PPPPPPPP for connections from the guest.
 *
 * A connection made before the guest's driver runs waits for it.  The guest
 * refusing it (nothing listens on the port) or not answering within
 * CONNECT_TIMEOUT closes the host's socket.
 */

#include <sys/types.h>
#include <sys/socket.h>
#include <sys/uio.h>
#include <sys/un.h>
#include <sys/time.h>
#include <sys/queue.h>
#include <sys/resource.h>

#include <stdio.h>
#include <stdarg.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <fcntl.h>
#include <inttypes.h>
#include <limits.h>
#include <poll.h>
#include <time.h>
#include <unistd.h>
#include <errno.h>

#include <xhyve/uvm_target.h>
#include <xhyve/pci_emul.h>
#include <xhyve/virtio.h>
#include <xhyve/xhyve.h>

#define VTSOCK_RINGSZ 256

#define VTSOCK_QUEUE_RX		0
#define VTSOCK_QUEUE_TX		1
#define VTSOCK_QUEUE_EVT	2
#define VTSOCK_QUEUES		3

/* Without indirect descriptors no valid chain is longer than the ring. */
#define VTSOCK_MAXSEGS		VTSOCK_RINGSZ

#define VTSOCK_MAXCONNS		1024
#define VTSOCK_MAXFWDS		4
#define VTSOCK_RSTRINGSZ	256

/* What the guest may send on a connection before the host has read it. */
#define VTSOCK_BUF_ALLOC	(512*1024)
/* The largest message guests send (XNU's VSOCK_MAX_PACKET_SIZE and Linux's
 * VIRTIO_VSOCK_MAX_PKT_BUF_SIZE). */
#define VTSOCK_MAX_MSG		(64*1024)

/* RX buffers one connection may fill before the others get a turn. */
#define VTSOCK_RX_BURST		16

/* All in milliseconds. */
#define CONNECT_TIMEOUT		5000
#define REQUEST_RESEND_MIN	5
#define REQUEST_RESEND_MAX	1000
#define CLOSE_TIMEOUT		30000
#define CLIENT_CHECK_INTERVAL	1000
#define ACCEPT_RETRY_DELAY	100

/*
 * Host capabilities
 */
#define VTSOCK_S_HOSTCAPS 0

/*
 * Config space "registers"
 */
struct vtsock_config {
	uint64_t guest_cid;
} __packed;

/*
 * Fixed-size block header
 */

struct virtio_sock_hdr {
	uint64_t src_cid;
	uint64_t dst_cid;
	uint32_t src_port;
	uint32_t dst_port;
	uint32_t len;
#define VIRTIO_VSOCK_TYPE_STREAM 1
	uint16_t type;
#define VIRTIO_VSOCK_OP_INVALID 0
	/* Connect operations */
#define VIRTIO_VSOCK_OP_REQUEST 1
#define VIRTIO_VSOCK_OP_RESPONSE 2
#define VIRTIO_VSOCK_OP_RST 3
#define VIRTIO_VSOCK_OP_SHUTDOWN 4
	/* To send payload */
#define VIRTIO_VSOCK_OP_RW 5
	/* Tell the peer our credit info */
#define VIRTIO_VSOCK_OP_CREDIT_UPDATE 6
	/* Request the peer to send the credit info to us */
#define VIRTIO_VSOCK_OP_CREDIT_REQUEST 7
	uint16_t op;
	uint32_t flags;
#define VIRTIO_VSOCK_FLAG_SHUTDOWN_RX (1U<<0) /* Peer will not receive any more data */
#define VIRTIO_VSOCK_FLAG_SHUTDOWN_TX (1U<<1) /* Peer will not transmit any more data */
#define VIRTIO_VSOCK_FLAG_SHUTDOWN_ALL (VIRTIO_VSOCK_FLAG_SHUTDOWN_RX|VIRTIO_VSOCK_FLAG_SHUTDOWN_TX)
	uint32_t buf_alloc;
	uint32_t fwd_cnt;
} __packed;

/* Protocol log on stderr, with UVM_VMM_VSOCK_DEBUG in the environment. */
static bool pci_vtsock_debug;
#define DPRINTF(...) do { if (pci_vtsock_debug) vtsock_log(__VA_ARGS__); } while (0)

struct vsock_addr {
	uint64_t cid;
	uint32_t port;
};
#define PRIcid "%08"PRIx64
#define PRIport "%08"PRIx32
#define PRIaddr PRIcid "." PRIport
#define FMTADDR(a) (a).cid, (a).port

#ifndef CONNECT_SOCKET_NAME
#define CONNECT_SOCKET_NAME "connect"
#endif

/* Reserved CIDs */
#define VMADDR_CID_ANY (uint64_t) -1U
#define VMADDR_CID_HOST 2

#define VMADDR_CID_MAX UINT32_MAX /* Athough CID's are 64-bit in the protocol, we only support 32-bits */

#define HELLO_LEN (8 + 1 + 8 + 1) /* %08x.%08x\n */

struct vtsock_conn {
	TAILQ_ENTRY(vtsock_conn) link;
	enum {
		CONN_HELLO,	 /* the host's client hasn't named its port yet */
		CONN_WAITING,	 /* REQUEST not sent (yet, or since a reset) */
		CONN_CONNECTING, /* REQUEST sent */
		CONN_CONNECTED,
		CONN_DRAINING,	 /* over for the guest; the host still has data
				  * to read or the guest a RST to receive */
	} state;
	int fd;
	short pollfd;		/* index in the poll set or -1 */

	struct vsock_addr local_addr;	/* the host's end */
	struct vsock_addr peer_addr;	/* the guest's end */

	int64_t since;		/* when the connection was made */
	int64_t resend_at;
	int64_t resend_delay;
	int64_t close_deadline;	/* for the guest's RST once both ways are shut */

	bool rd_ready;		/* the last poll or read promised more data */
	bool rd_eof;
	bool client_gone;
	bool wr_shut;

	bool want_response;
	bool want_shutdown;
	bool want_rst;
	bool want_credit_update;
	bool credit_requested;

	uint32_t local_shutdown, peer_shutdown; /* VIRTIO_VSOCK_FLAG_* */

	uint32_t rx_cnt;	/* sent to the guest */
	uint32_t peer_buf_alloc;
	uint32_t peer_fwd_cnt;
	uint32_t credit_request_cnt; /* rx_cnt at the last CREDIT_REQUEST */

	uint32_t tx_cnt;	/* received from the guest */
	uint32_t fwd_cnt;	/* of which the host's socket took this much */
	uint32_t sent_fwd_cnt;	/* and this is what the guest knows */

	uint8_t *buf;		/* VTSOCK_BUF_ALLOC bytes, made when needed */
	uint32_t buf_head, buf_used;

	char hello[HELLO_LEN + 1];
	size_t hello_len;
};

struct pci_vtsock_forward {
	int listen_fd;
	uint32_t port;
};

struct vtsock_rst {
	struct vsock_addr local_addr, peer_addr;
	uint16_t type;
};

/*
 * Per-device softc
 */
TAILQ_HEAD(vtsock_conn_list, vtsock_conn);
struct pci_vtsock_softc {
	struct virtio_softc vssc_vs;
	pthread_mutex_t vssc_mtx;
	char *path;
	struct vqueue_info vssc_vqs[VTSOCK_QUEUES];
	struct vtsock_config vssc_cfg;

	/* These three and the queues are protected by io_mtx. */
	pthread_mutex_t io_mtx;
	bool driver_ok;
	int64_t driver_ok_at;
	bool guest_heard;	/* a message from it since then */
	bool guest_reset;	/* the thread hasn't cleaned up after a reset */

	int kick_fd, wake_fd;	/* write to kick, poll on wake */
	bool kick_pending;

	/* The rest belongs to the thread. */
	pthread_t thread;
	bool broken;		/* the guest's queues make no sense */
	bool rx_starved;	/* there is more to send than RX buffers */
	bool bad_cid_logged;
	struct vtsock_conn_list conns;
	int nr_conns;
	uint32_t next_port;
	int64_t accept_after;
	struct vtsock_rst rsts[VTSOCK_RSTRINGSZ]; /* for unknown connections */
	int rst_head, nr_rsts;

	int connect_fd;
	struct pci_vtsock_forward fwds[VTSOCK_MAXFWDS];
	int nr_fwds;
};

static void pci_vtsock_reset(void *);
static void pci_vtsock_set_status(void *, uint8_t);
static int pci_vtsock_cfgread(void *, int, int, uint32_t *);
static int pci_vtsock_cfgwrite(void *, int, int, uint32_t);

static struct virtio_consts vtsock_vi_consts = {
	.vc_name = "vtsock",
	.vc_nvq = VTSOCK_QUEUES,
	.vc_cfgsize = sizeof(struct vtsock_config),
	.vc_reset = pci_vtsock_reset,
	.vc_cfgread = pci_vtsock_cfgread,
	.vc_cfgwrite = pci_vtsock_cfgwrite,
	.vc_hv_caps = VTSOCK_S_HOSTCAPS,
	.vc_set_status = pci_vtsock_set_status,
};

static const char * const opnames[] = {
	[VIRTIO_VSOCK_OP_INVALID] = "INVALID",
	[VIRTIO_VSOCK_OP_REQUEST] = "REQUEST",
	[VIRTIO_VSOCK_OP_RESPONSE] = "RESPONSE",
	[VIRTIO_VSOCK_OP_RST] = "RST",
	[VIRTIO_VSOCK_OP_SHUTDOWN] = "SHUTDOWN",
	[VIRTIO_VSOCK_OP_RW] = "RW",
	[VIRTIO_VSOCK_OP_CREDIT_UPDATE] = "CREDIT_UPDATE",
	[VIRTIO_VSOCK_OP_CREDIT_REQUEST] = "CREDIT_REQUEST"
};

static int64_t
now_ms(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ((int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000);
}

static void vtsock_log(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void
vtsock_log(const char *fmt, ...)
{
	char line[256];
	int64_t t = now_ms();
	va_list ap;

	va_start(ap, fmt);
	vsnprintf(line, sizeof(line), fmt, ap);
	va_end(ap);
	fprintf(stderr, "vsock %"PRId64".%03d %s\n", t / 1000, (int)(t % 1000),
		line);
}

static void
log_hdr(const char *dir, const struct virtio_sock_hdr *hdr)
{
	DPRINTF("%s "PRIaddr" > "PRIaddr" %s len %"PRIu32" type %u flags %"PRIx32
		" buf_alloc %"PRIu32" fwd_cnt %"PRIu32,
		dir, hdr->src_cid, hdr->src_port, hdr->dst_cid, hdr->dst_port,
		hdr->op < nitems(opnames) ? opnames[hdr->op] : "?", hdr->len,
		hdr->type, hdr->flags, hdr->buf_alloc, hdr->fwd_cnt);
}

static void
kick(struct pci_vtsock_softc *sc)
{
	char c = 0;

	if (!__atomic_exchange_n(&sc->kick_pending, true, __ATOMIC_SEQ_CST))
		(void)!write(sc->kick_fd, &c, 1);
}

/* Host sockets */

static int
set_nonblock(int fd)
{
	int flags = fcntl(fd, F_GETFL);

	return (flags < 0 ? -1 : fcntl(fd, F_SETFL, flags | O_NONBLOCK));
}

static void
set_buffer(int fd, int opt)
{
	int size;

	/* The system may allow less; the default works too, only slower. */
	for (size = VTSOCK_BUF_ALLOC; size >= 64*1024; size /= 2)
		if (setsockopt(fd, SOL_SOCKET, opt, &size, sizeof(size)) == 0)
			break;
}

static int
setup_socket(int fd)
{
	if (set_nonblock(fd) < 0)
		return (-1);
	set_buffer(fd, SO_SNDBUF);
	set_buffer(fd, SO_RCVBUF);
	return (0);
}

/*
 * True when the client closed its socket, false when it only shut down its
 * sending side.  Asking for POLLOUT alone tells the two apart on macOS, where
 * POLLHUP with POLLIN also stands for the latter.
 */
static bool
client_gone(struct vtsock_conn *c)
{
	struct pollfd p = { .fd = c->fd, .events = POLLOUT };

	if (!c->client_gone && poll(&p, 1, 0) == 1 &&
	    (p.revents & (POLLHUP | POLLERR | POLLNVAL)))
		c->client_gone = true;
	return (c->client_gone);
}

/* Connections */

static struct vtsock_conn *
conn_new(struct pci_vtsock_softc *sc, int fd)
{
	struct vtsock_conn *c;

	if (sc->nr_conns >= VTSOCK_MAXCONNS) {
		DPRINTF("too many connections");
		return (NULL);
	}
	c = calloc(1, sizeof(*c));
	if (c == NULL)
		return (NULL);
	c->fd = fd;
	c->pollfd = -1;
	c->since = now_ms();
	TAILQ_INSERT_TAIL(&sc->conns, c, link);
	sc->nr_conns++;
	return (c);
}

static void
conn_free(struct pci_vtsock_softc *sc, struct vtsock_conn *c)
{
	DPRINTF("closed "PRIaddr" <> "PRIaddr, FMTADDR(c->local_addr),
		FMTADDR(c->peer_addr));
	if (c->fd >= 0)
		close(c->fd);
	free(c->buf);
	TAILQ_REMOVE(&sc->conns, c, link);
	sc->nr_conns--;
	free(c);
}

static struct vtsock_conn *
conn_lookup(struct pci_vtsock_softc *sc, struct vsock_addr local_addr,
	    struct vsock_addr peer_addr)
{
	struct vtsock_conn *c;

	TAILQ_FOREACH(c, &sc->conns, link)
		if ((c->state == CONN_CONNECTING || c->state == CONN_CONNECTED) &&
		    c->local_addr.port == local_addr.port &&
		    c->peer_addr.port == peer_addr.port &&
		    c->local_addr.cid == local_addr.cid &&
		    c->peer_addr.cid == peer_addr.cid)
			return (c);
	return (NULL);
}

/* A new connection doesn't wait for the turns of all others: beside hundreds that takes longer than Linux waits for an answer. */
static void
conn_first(struct pci_vtsock_softc *sc, struct vtsock_conn *c)
{
	TAILQ_REMOVE(&sc->conns, c, link);
	TAILQ_INSERT_HEAD(&sc->conns, c, link);
}

/* The connection is over for the guest. */
static void
conn_drain(struct vtsock_conn *c, bool rst)
{
	c->state = CONN_DRAINING;
	c->want_rst = rst;
	if (c->buf_used == 0 && c->fd >= 0) {
		close(c->fd);
		c->fd = -1;
	}
}

static bool
conn_reading(const struct vtsock_conn *c)
{
	return (c->state == CONN_CONNECTED && !c->rd_eof &&
		!(c->peer_shutdown & VIRTIO_VSOCK_FLAG_SHUTDOWN_RX));
}

static uint32_t
conn_peer_free(const struct vtsock_conn *c)
{
	uint32_t in_flight = c->rx_cnt - c->peer_fwd_cnt;

	return (in_flight < c->peer_buf_alloc ? c->peer_buf_alloc - in_flight : 0);
}

static void
conn_local_shutdown(struct vtsock_conn *c, uint32_t flags)
{
	if ((c->local_shutdown | flags) != c->local_shutdown) {
		c->local_shutdown |= flags;
		c->want_shutdown = true;
	}
}

static void
conn_check_client(struct vtsock_conn *c)
{
	if (client_gone(c))
		conn_local_shutdown(c, VIRTIO_VSOCK_FLAG_SHUTDOWN_ALL);
}

/* The client takes no more data. */
static void
conn_epipe(struct vtsock_conn *c)
{
	c->fwd_cnt += c->buf_used;
	c->buf_used = 0;
	conn_local_shutdown(c, VIRTIO_VSOCK_FLAG_SHUTDOWN_RX);
}

static void
conn_flush(struct vtsock_conn *c)
{
	while (c->buf_used > 0) {
		uint32_t first = min(c->buf_used, VTSOCK_BUF_ALLOC - c->buf_head);
		struct iovec iov[2] = {
			{ .iov_base = c->buf + c->buf_head, .iov_len = first },
			{ .iov_base = c->buf, .iov_len = c->buf_used - first },
		};
		ssize_t n = writev(c->fd, iov, iov[1].iov_len ? 2 : 1);

		if (n < 0) {
			if (errno == EINTR)
				continue;
			if (errno != EAGAIN)
				conn_epipe(c);
			break;
		}
		c->buf_head = (c->buf_head + (uint32_t)n) % VTSOCK_BUF_ALLOC;
		c->buf_used -= (uint32_t)n;
		c->fwd_cnt += (uint32_t)n;
	}
	if (c->buf_used > 0)
		return;
	if (c->state == CONN_DRAINING) {
		close(c->fd);
		c->fd = -1;
	} else if ((c->peer_shutdown & VIRTIO_VSOCK_FLAG_SHUTDOWN_TX) &&
		   !c->wr_shut) {
		shutdown(c->fd, SHUT_WR);
		c->wr_shut = true;
	}
}

/* False if the guest sent more than it may. */
static bool
conn_write(struct vtsock_conn *c, struct iovec *iov, int n, uint32_t len)
{
	ssize_t done = 0;

	c->tx_cnt += len;
	if (c->local_shutdown & VIRTIO_VSOCK_FLAG_SHUTDOWN_RX) {
		/* Sent before the guest knew. */
		c->fwd_cnt += len;
		return (true);
	}
	if (len > VTSOCK_BUF_ALLOC - c->buf_used)
		return (false);

	if (c->buf_used == 0) {
		do
			done = writev(c->fd, iov, n);
		while (done < 0 && errno == EINTR);
		if (done < 0) {
			if (errno != EAGAIN) {
				c->fwd_cnt += len;
				conn_epipe(c);
				return (true);
			}
			done = 0;
		}
		c->fwd_cnt += (uint32_t)done;
		len -= (uint32_t)done;
		if (len == 0)
			return (true);
		vq_iov_skip(&iov, &n, (size_t)done);
		c->buf_head = 0;
	}

	if (c->buf == NULL) {
		c->buf = malloc(VTSOCK_BUF_ALLOC);
		if (c->buf == NULL)
			return (false);
	}
	for (; n > 0; iov++, n--) {
		uint32_t tail = (c->buf_head + c->buf_used) % VTSOCK_BUF_ALLOC;
		uint32_t bytes = (uint32_t)iov->iov_len;
		uint32_t first = min(bytes, VTSOCK_BUF_ALLOC - tail);

		memcpy(c->buf + tail, iov->iov_base, first);
		memcpy(c->buf, (char *)iov->iov_base + first, bytes - first);
		c->buf_used += bytes;
	}
	return (true);
}

/*
 * The guest must hear about room for more data before it would have to wait
 * for it, but not after every message: each update costs it an interrupt.
 */
static bool
conn_credit_due(const struct vtsock_conn *c)
{
	uint32_t news = c->fwd_cnt - c->sent_fwd_cnt;
	uint32_t known_free = VTSOCK_BUF_ALLOC - (c->tx_cnt - c->sent_fwd_cnt);

	if (c->want_credit_update)
		return (true);
	if (news == 0 || (c->peer_shutdown & VIRTIO_VSOCK_FLAG_SHUTDOWN_TX))
		return (false);
	return (news >= VTSOCK_BUF_ALLOC / 4 ||
		(known_free < 2 * VTSOCK_MAX_MSG &&
		 (news >= VTSOCK_MAX_MSG || c->buf_used == 0)));
}

static struct vtsock_conn *
connect_host(struct pci_vtsock_softc *sc, struct vsock_addr local_addr,
	     struct vsock_addr peer_addr)
{
	struct sockaddr_un un;
	struct vtsock_conn *c;
	int fd;

	memset(&un, 0, sizeof(un));
	un.sun_family = AF_UNIX;
	snprintf(un.sun_path, sizeof(un.sun_path), "%s/"PRIaddr, sc->path,
		 FMTADDR(local_addr));

	fd = socket(AF_UNIX, SOCK_STREAM, 0);
	if (fd < 0) {
		DPRINTF("socket: %s", strerror(errno));
		return (NULL);
	}
	if (setup_socket(fd) < 0 ||
	    connect(fd, (struct sockaddr *)&un, sizeof(un)) < 0) {
		DPRINTF("connect to %s: %s", un.sun_path, strerror(errno));
		close(fd);
		return (NULL);
	}
	c = conn_new(sc, fd);
	if (c == NULL) {
		close(fd);
		return (NULL);
	}
	c->local_addr = local_addr;
	c->peer_addr = peer_addr;
	return (c);
}

/* The client has named its port, or it is a forwarded one. */
static void
conn_start(struct pci_vtsock_softc *sc, struct vtsock_conn *c, uint32_t port)
{
	struct vtsock_conn *other;

	c->peer_addr.cid = sc->vssc_cfg.guest_cid;
	c->peer_addr.port = port;
	c->local_addr.cid = VMADDR_CID_HOST;
	do {
		/* Above TCP's ports; no reuse until the counter wraps. */
		if (++sc->next_port <= 0xffff || sc->next_port == UINT32_MAX)
			sc->next_port = 0x10000;
		TAILQ_FOREACH(other, &sc->conns, link)
			if (other != c && other->local_addr.port == sc->next_port)
				break;
	} while (other != NULL);
	c->local_addr.port = sc->next_port;
	c->since = now_ms();
	c->state = CONN_WAITING;
	conn_first(sc, c);
	DPRINTF("host connects "PRIaddr" <> "PRIaddr"%s", FMTADDR(c->local_addr),
		FMTADDR(c->peer_addr),
		sc->driver_ok ? "" : " (waits for the guest's driver)");
}

/* Reads no further than the hello, the rest is for the guest. */
static void
conn_hello(struct pci_vtsock_softc *sc, struct vtsock_conn *c)
{
	uint64_t cid;
	uint32_t port;
	ssize_t n;
	int end = 0;

	n = read(c->fd, c->hello + c->hello_len, HELLO_LEN - c->hello_len);
	if (n < 0 && (errno == EAGAIN || errno == EINTR))
		return;
	if (n <= 0) {
		DPRINTF("client left without naming a port");
		conn_free(sc, c);
		return;
	}
	c->hello_len += (size_t)n;
	if (c->hello_len < HELLO_LEN)
		return;
	if (sscanf(c->hello, "%8"SCNx64".%8"SCNx32"%n", &cid, &port, &end) != 2 ||
	    end != HELLO_LEN - 1 || c->hello[end] != '\n' ||
	    cid != sc->vssc_cfg.guest_cid) {
		DPRINTF("client asked for a bad address");
		conn_free(sc, c);
		return;
	}
	conn_start(sc, c, port);
}

static void
accept_clients(struct pci_vtsock_softc *sc, int listen_fd, const uint32_t *port)
{
	struct vtsock_conn *c;
	int fd;

	while ((fd = accept(listen_fd, NULL, NULL)) >= 0) {
		if (setup_socket(fd) < 0 || (c = conn_new(sc, fd)) == NULL) {
			close(fd);
			continue;
		}
		if (port != NULL)
			conn_start(sc, c, *port);
		else
			conn_hello(sc, c);
	}
	if (errno != EAGAIN && errno != EINTR && errno != ECONNABORTED) {
		fprintf(stderr, "vsock: accept: %s\r\n", strerror(errno));
		sc->accept_after = now_ms() + ACCEPT_RETRY_DELAY;
	}
}

/* Host to guest */

/* False if there is no usable chain; *room is what it holds. */
static bool
rx_chain(struct pci_vtsock_softc *sc, struct iovec *iov, int *n, uint16_t *idx,
	 size_t *room)
{
	struct vqueue_info *vq = &sc->vssc_vqs[VTSOCK_QUEUE_RX];

	while (vq_has_descs(vq)) {
		*n = vq_getchain(vq, idx, iov, VTSOCK_MAXSEGS, NULL);
		if (*n <= 0 || *n > VTSOCK_MAXSEGS) {
			sc->broken = true;
			return (false);
		}
		*room = vq_iov_total(iov, *n);
		if (*room >= sizeof(struct virtio_sock_hdr))
			return (true);
		vq_relchain(vq, *idx, 0);
	}
	sc->rx_starved = true;
	return (false);
}

static void
conn_hdr(struct vtsock_conn *c, struct virtio_sock_hdr *hdr, uint16_t op,
	 uint32_t flags, uint32_t len)
{
	*hdr = (struct virtio_sock_hdr) {
		.src_cid = c->local_addr.cid,
		.src_port = c->local_addr.port,
		.dst_cid = c->peer_addr.cid,
		.dst_port = c->peer_addr.port,
		.len = len,
		.type = VIRTIO_VSOCK_TYPE_STREAM,
		.op = op,
		.flags = flags,
		.buf_alloc = VTSOCK_BUF_ALLOC,
		.fwd_cnt = c->fwd_cnt,
	};
	c->sent_fwd_cnt = c->fwd_cnt;
	/*
	 * XNU stores a REQUEST's credit with the listening socket, not with
	 * the new one, so there it doesn't count.
	 */
	if (op != VIRTIO_VSOCK_OP_REQUEST)
		c->want_credit_update = false;
}

static bool
rx_send(struct pci_vtsock_softc *sc, const struct virtio_sock_hdr *hdr)
{
	struct iovec iov[VTSOCK_MAXSEGS];
	uint16_t idx;
	size_t room;
	int n;

	if (!rx_chain(sc, iov, &n, &idx, &room))
		return (false);
	log_hdr("host>guest", hdr);
	vq_iov_write(iov, hdr, sizeof(*hdr));
	vq_relchain(&sc->vssc_vqs[VTSOCK_QUEUE_RX], idx, sizeof(*hdr));
	return (true);
}

static bool
conn_send(struct pci_vtsock_softc *sc, struct vtsock_conn *c, uint16_t op,
	  uint32_t flags)
{
	struct virtio_sock_hdr hdr;

	if (!vq_has_descs(&sc->vssc_vqs[VTSOCK_QUEUE_RX])) {
		sc->rx_starved = true;
		return (false);
	}
	conn_hdr(c, &hdr, op, flags, 0);
	return (rx_send(sc, &hdr));
}

/* Moves one chain's worth of data; false if there is nothing to move. */
static bool
conn_send_data(struct pci_vtsock_softc *sc, struct vtsock_conn *c)
{
	struct vqueue_info *vq = &sc->vssc_vqs[VTSOCK_QUEUE_RX];
	struct iovec iov[VTSOCK_MAXSEGS], data[VTSOCK_MAXSEGS], *d = data;
	struct virtio_sock_hdr hdr;
	uint32_t peer_free = conn_peer_free(c);
	uint16_t idx;
	size_t room;
	ssize_t len;
	int n, dn;

	if (peer_free == 0 || !rx_chain(sc, iov, &n, &idx, &room))
		return (false);

	room -= sizeof(hdr);
	if (room == 0) {
		vq_relchain(vq, idx, 0);
		return (true);
	}
	room = min(room, peer_free);
	memcpy(data, iov, (size_t)n * sizeof(iov[0]));
	dn = n;
	vq_iov_skip(&d, &dn, sizeof(hdr));
	vq_iov_clip(d, &dn, room);
	do
		len = readv(c->fd, d, dn);
	while (len < 0 && errno == EINTR);
	if (len <= 0) {
		vq_retchain(vq);
		c->rd_ready = false;
		if (len < 0 && errno == EAGAIN)
			return (false);
		c->rd_eof = true;
		conn_local_shutdown(c, VIRTIO_VSOCK_FLAG_SHUTDOWN_TX);
		conn_check_client(c);
		return (false);
	}
	if ((size_t)len < room)
		c->rd_ready = false;

	c->rx_cnt += (uint32_t)len;
	conn_hdr(c, &hdr, VIRTIO_VSOCK_OP_RW, 0, (uint32_t)len);
	log_hdr("host>guest", &hdr);
	vq_iov_write(iov, &hdr, sizeof(hdr));
	vq_relchain(vq, idx, (uint32_t)(sizeof(hdr) + (size_t)len));
	return (true);
}

/*
 * XNU announces free space only once most of its buffer has been read, so
 * ask when half of it is in use and there is more to send.
 */
static bool
conn_credit_wanted(const struct vtsock_conn *c)
{
	return (c->rd_ready && !c->credit_requested &&
		conn_peer_free(c) < c->peer_buf_alloc / 2 &&
		c->rx_cnt - c->credit_request_cnt >= c->peer_buf_alloc / 4);
}

/* Returns true if something was sent. */
static bool
conn_send_pending(struct pci_vtsock_softc *sc, struct vtsock_conn *c,
		  int64_t now)
{
	bool sent = false;
	int i;

	switch (c->state) {
	case CONN_HELLO:
		return (false);

	case CONN_WAITING:
		c->resend_delay = REQUEST_RESEND_MIN;
		c->resend_at = now;
		/* FALLTHROUGH */
	case CONN_CONNECTING:
		/*
		 * XNU drops a REQUEST without an answer when it comes between
		 * the driver posting its RX buffers and registering with the
		 * vsock domain, so repeat it until anything has come from the
		 * guest.  Later a repetition would only do harm: it can reach
		 * the guest after a short connection is over.
		 */
		if (now < c->resend_at || client_gone(c) ||
		    !conn_send(sc, c, VIRTIO_VSOCK_OP_REQUEST, 0))
			return (false);
		c->state = CONN_CONNECTING;
		c->resend_at = sc->guest_heard ? INT64_MAX :
			now + c->resend_delay;
		c->resend_delay = min(c->resend_delay * 2, REQUEST_RESEND_MAX);
		return (true);

	case CONN_CONNECTED:
		if (c->want_response) {
			if (!conn_send(sc, c, VIRTIO_VSOCK_OP_RESPONSE, 0))
				return (sent);
			c->want_response = false;
			sent = true;
		}
		for (i = 0; i < VTSOCK_RX_BURST && conn_reading(c) &&
		     c->rd_ready && conn_send_data(sc, c); i++)
			sent = true;
		if (c->want_shutdown) {
			if (!conn_send(sc, c, VIRTIO_VSOCK_OP_SHUTDOWN,
				       c->local_shutdown))
				return (sent);
			c->want_shutdown = false;
			sent = true;
		}
		if (conn_reading(c) && conn_credit_wanted(c)) {
			if (!conn_send(sc, c, VIRTIO_VSOCK_OP_CREDIT_REQUEST, 0))
				return (sent);
			c->credit_requested = true;
			c->credit_request_cnt = c->rx_cnt;
			sent = true;
		}
		if (conn_credit_due(c)) {
			if (!conn_send(sc, c, VIRTIO_VSOCK_OP_CREDIT_UPDATE, 0))
				return (sent);
			sent = true;
		}
		return (sent);

	case CONN_DRAINING:
		if (c->want_rst && conn_send(sc, c, VIRTIO_VSOCK_OP_RST, 0)) {
			c->want_rst = false;
			sent = true;
		}
		return (sent);
	}
	return (false);
}

static bool
rx_process(struct pci_vtsock_softc *sc, int64_t now)
{
	struct vtsock_conn *c;
	bool sent = false;
	int i;

	sc->rx_starved = false;
	while (sc->nr_rsts > 0) {
		struct vtsock_rst *r = &sc->rsts[sc->rst_head];
		struct virtio_sock_hdr hdr = {
			.src_cid = r->local_addr.cid,
			.src_port = r->local_addr.port,
			.dst_cid = r->peer_addr.cid,
			.dst_port = r->peer_addr.port,
			.type = r->type,
			.op = VIRTIO_VSOCK_OP_RST,
		};
		if (!rx_send(sc, &hdr))
			return (sent);
		sc->rst_head = (sc->rst_head + 1) % VTSOCK_RSTRINGSZ;
		sc->nr_rsts--;
		sent = true;
	}

	for (i = sc->nr_conns; i > 0 && !sc->rx_starved && !sc->broken; i--) {
		c = TAILQ_FIRST(&sc->conns);
		if (conn_send_pending(sc, c, now))
			sent = true;
		/* With no buffers left it goes first next time. */
		if (!sc->rx_starved) {
			TAILQ_REMOVE(&sc->conns, c, link);
			TAILQ_INSERT_TAIL(&sc->conns, c, link);
		}
	}
	return (sent);
}

/* Guest to host */

static void
queue_rst(struct pci_vtsock_softc *sc, const struct virtio_sock_hdr *hdr)
{
	struct vtsock_rst *r;

	if (hdr->op == VIRTIO_VSOCK_OP_RST)
		return;
	r = &sc->rsts[(sc->rst_head + sc->nr_rsts++) % VTSOCK_RSTRINGSZ];
	r->local_addr.cid = hdr->dst_cid;
	r->local_addr.port = hdr->dst_port;
	r->peer_addr.cid = hdr->src_cid;
	r->peer_addr.port = hdr->src_port;
	r->type = hdr->type;
}

static void
tx_message(struct pci_vtsock_softc *sc, const struct virtio_sock_hdr *hdr,
	   struct iovec *iov, int n)
{
	struct vsock_addr local_addr = { hdr->dst_cid, hdr->dst_port };
	struct vsock_addr peer_addr = { hdr->src_cid, hdr->src_port };
	struct vtsock_conn *c;

	log_hdr("guest>host", hdr);
	sc->guest_heard = true;

	if (hdr->src_cid != sc->vssc_cfg.guest_cid && !sc->bad_cid_logged) {
		sc->bad_cid_logged = true;
		fprintf(stderr, "vsock: the guest thinks its CID is %"PRIu64
			", not %"PRIu64"\r\n", hdr->src_cid,
			sc->vssc_cfg.guest_cid);
	}
	if (hdr->src_cid != sc->vssc_cfg.guest_cid ||
	    hdr->dst_cid != VMADDR_CID_HOST ||
	    hdr->type != VIRTIO_VSOCK_TYPE_STREAM) {
		queue_rst(sc, hdr);
		return;
	}

	c = conn_lookup(sc, local_addr, peer_addr);

	if (hdr->op == VIRTIO_VSOCK_OP_REQUEST) {
		struct vtsock_conn *old;

		uvm_guest_called();
		if (c != NULL) {
			conn_drain(c, true);
			return;
		}
		/* A RST still queued for the ports' last use would hit the
		 * new connection. */
		TAILQ_FOREACH(old, &sc->conns, link)
			if (old->want_rst &&
			    old->local_addr.port == local_addr.port &&
			    old->peer_addr.port == peer_addr.port)
				old->want_rst = false;
		c = connect_host(sc, local_addr, peer_addr);
		if (c == NULL) {
			queue_rst(sc, hdr);
			return;
		}
		c->peer_buf_alloc = hdr->buf_alloc;
		c->peer_fwd_cnt = hdr->fwd_cnt;
		c->state = CONN_CONNECTED;
		c->want_response = true;
		c->rd_ready = true;
		conn_first(sc, c);
		return;
	}

	if (c == NULL) {
		queue_rst(sc, hdr);
		return;
	}
	if (hdr->op == VIRTIO_VSOCK_OP_RST) {
		conn_drain(c, false);
		return;
	}

	c->peer_buf_alloc = hdr->buf_alloc;
	c->peer_fwd_cnt = hdr->fwd_cnt;

	if (c->state == CONN_CONNECTING) {
		if (hdr->op != VIRTIO_VSOCK_OP_RESPONSE) {
			conn_drain(c, true);
			return;
		}
		c->state = CONN_CONNECTED;
		c->rd_ready = true;
		/* See conn_hdr(): saves XNU asking before it can send. */
		c->want_credit_update = true;
		return;
	}

	switch (hdr->op) {
	case VIRTIO_VSOCK_OP_RESPONSE:
		break;
	case VIRTIO_VSOCK_OP_SHUTDOWN:
		c->peer_shutdown |= hdr->flags & VIRTIO_VSOCK_FLAG_SHUTDOWN_ALL;
		if (c->peer_shutdown == VIRTIO_VSOCK_FLAG_SHUTDOWN_ALL) {
			conn_drain(c, true);
			break;
		}
		if (hdr->flags & VIRTIO_VSOCK_FLAG_SHUTDOWN_RX)
			shutdown(c->fd, SHUT_RD);
		conn_flush(c);
		break;
	case VIRTIO_VSOCK_OP_RW:
		if ((c->peer_shutdown & VIRTIO_VSOCK_FLAG_SHUTDOWN_TX) ||
		    vq_iov_total(iov, n) < hdr->len) {
			conn_drain(c, true);
			break;
		}
		vq_iov_clip(iov, &n, hdr->len);
		if (n > 0 && !conn_write(c, iov, n, hdr->len))
			conn_drain(c, true);
		break;
	case VIRTIO_VSOCK_OP_CREDIT_UPDATE:
		c->credit_requested = false;
		break;
	case VIRTIO_VSOCK_OP_CREDIT_REQUEST:
		c->want_credit_update = true;
		break;
	default:
		conn_drain(c, true);
		break;
	}
}

static bool
tx_process(struct pci_vtsock_softc *sc)
{
	struct vqueue_info *vq = &sc->vssc_vqs[VTSOCK_QUEUE_TX];
	struct iovec iov_array[VTSOCK_MAXSEGS], *iov;
	struct virtio_sock_hdr hdr;
	bool worked = false;
	uint16_t idx;
	int i, n;

	/*
	 * Every message may need a RST, so stop while those can't be sent:
	 * the guest has to post RX buffers first ("Virtqueue Flow Control"
	 * in the specification).
	 */
	for (i = 0; i < VTSOCK_RINGSZ && sc->nr_rsts < VTSOCK_RSTRINGSZ &&
	     vq_has_descs(vq); i++) {
		iov = iov_array;
		n = vq_getchain(vq, &idx, iov, VTSOCK_MAXSEGS, NULL);
		if (n <= 0 || n > VTSOCK_MAXSEGS) {
			sc->broken = true;
			return (worked);
		}
		if (vq_iov_total(iov, n) >= sizeof(hdr)) {
			vq_iov_read(iov, &hdr, sizeof(hdr));
			vq_iov_skip(&iov, &n, sizeof(hdr));
			tx_message(sc, &hdr, iov, n);
		}
		vq_relchain(vq, idx, 0);
		worked = true;
	}
	return (worked);
}

/* The thread */

static void
handle_guest_reset(struct pci_vtsock_softc *sc)
{
	struct vtsock_conn *c;

	sc->nr_rsts = 0;
	TAILQ_FOREACH(c, &sc->conns, link)
		if (c->state == CONN_CONNECTING)
			c->state = CONN_WAITING;
		else if (c->state == CONN_CONNECTED ||
			 c->state == CONN_DRAINING)
			conn_drain(c, false);
}

/* Whatever depends on time alone.  Returns when to look again. */
static int64_t
handle_timers(struct pci_vtsock_softc *sc, int64_t now)
{
	struct vtsock_conn *c, *next;
	int64_t wake = INT64_MAX, expires;
	bool in_shut, out_shut;

	TAILQ_FOREACH_SAFE(c, &sc->conns, link, next) {
		switch (c->state) {
		case CONN_HELLO:
			break;
		case CONN_WAITING:
		case CONN_CONNECTING:
			expires = INT64_MAX;
			if (sc->driver_ok)
				expires = CONNECT_TIMEOUT +
				    (c->since > sc->driver_ok_at ?
				     c->since : sc->driver_ok_at);
			if (now >= expires || client_gone(c)) {
				DPRINTF(PRIaddr" <> "PRIaddr": %s",
					FMTADDR(c->local_addr),
					FMTADDR(c->peer_addr), now >= expires ?
					"no answer from the guest" :
					"the client gave up");
				if (c->state == CONN_WAITING) {
					conn_free(sc, c);
				} else {
					conn_drain(c, true);
					wake = now;
				}
				break;
			}
			wake = min(wake, expires);
			wake = min(wake, now + CLIENT_CHECK_INTERVAL);
			/* If it is overdue it waits for an RX buffer. */
			if (c->state == CONN_CONNECTING && c->resend_at > now)
				wake = min(wake, c->resend_at);
			break;
		case CONN_CONNECTED:
			if (c->rd_eof && !c->client_gone) {
				conn_check_client(c);
				if (c->client_gone)
					wake = now;
				else
					wake = min(wake, now + CLIENT_CHECK_INTERVAL);
			}
			else if (!c->client_gone && !c->rd_eof &&
			    (conn_peer_free(c) == 0 || !conn_reading(c))) {
				if (client_gone(c)) {
					conn_local_shutdown(c, conn_reading(c) ?
					    VIRTIO_VSOCK_FLAG_SHUTDOWN_RX :
					    VIRTIO_VSOCK_FLAG_SHUTDOWN_ALL);
					wake = now;
				} else
					wake = min(wake, now + CLIENT_CHECK_INTERVAL);
			}
			in_shut = (c->local_shutdown & VIRTIO_VSOCK_FLAG_SHUTDOWN_TX) ||
				(c->peer_shutdown & VIRTIO_VSOCK_FLAG_SHUTDOWN_RX);
			out_shut = (c->local_shutdown & VIRTIO_VSOCK_FLAG_SHUTDOWN_RX) ||
				(c->peer_shutdown & VIRTIO_VSOCK_FLAG_SHUTDOWN_TX);
			if (!in_shut || !out_shut)
				break;
			if (c->close_deadline == 0)
				c->close_deadline = now + CLOSE_TIMEOUT;
			if (now >= c->close_deadline) {
				conn_drain(c, true);
				wake = now;
			} else {
				wake = min(wake, c->close_deadline);
			}
			break;
		case CONN_DRAINING:
			if (c->fd < 0 && !c->want_rst)
				conn_free(sc, c);
			break;
		}
	}
	return (wake);
}

static int
build_poll_set(struct pci_vtsock_softc *sc, struct pollfd *p, int64_t now)
{
	struct vtsock_conn *c;
	bool accepting = now >= sc->accept_after;
	int i, n = 0;

	p[n++] = (struct pollfd) { .fd = sc->wake_fd, .events = POLLIN };
	p[n++] = (struct pollfd) { .fd = accepting ? sc->connect_fd : -1,
				   .events = POLLIN };
	for (i = 0; i < sc->nr_fwds; i++)
		p[n++] = (struct pollfd) {
			.fd = accepting ? sc->fwds[i].listen_fd : -1,
			.events = POLLIN };

	/* A closed socket is always ready, so list only what has a use. */
	TAILQ_FOREACH(c, &sc->conns, link) {
		short events = 0;

		if (c->state == CONN_HELLO || (conn_reading(c) && !c->rd_ready &&
		    conn_peer_free(c) > 0))
			events |= POLLIN;
		if (c->buf_used > 0)
			events |= POLLOUT;
		c->pollfd = -1;
		if (events != 0) {
			c->pollfd = (short)n;
			p[n++] = (struct pollfd) { .fd = c->fd, .events = events };
		}
	}
	return (n);
}

static void
handle_poll_set(struct pci_vtsock_softc *sc, const struct pollfd *p)
{
	struct vtsock_conn *c, *next;
	char drain[16];
	int i;

	if (p[0].revents != 0) {
		(void)!read(sc->wake_fd, drain, sizeof(drain));
		__atomic_store_n(&sc->kick_pending, false, __ATOMIC_SEQ_CST);
	}
	TAILQ_FOREACH_SAFE(c, &sc->conns, link, next) {
		if (c->pollfd < 0 || p[c->pollfd].revents == 0)
			continue;
		if (c->state == CONN_HELLO) {
			conn_hello(sc, c);
			continue;
		}
		if (c->buf_used > 0)
			conn_flush(c);
		if (p[c->pollfd].events & POLLIN)
			c->rd_ready = true;
	}
	if (p[1].revents != 0)
		accept_clients(sc, sc->connect_fd, NULL);
	for (i = 0; i < sc->nr_fwds; i++)
		if (p[2 + i].revents != 0)
			accept_clients(sc, sc->fwds[i].listen_fd,
				       &sc->fwds[i].port);
}

static void *
pci_vtsock_thread(void *vsc)
{
	struct pci_vtsock_softc *sc = vsc;
	struct vqueue_info *rxq = &sc->vssc_vqs[VTSOCK_QUEUE_RX];
	struct vqueue_info *txq = &sc->vssc_vqs[VTSOCK_QUEUE_TX];
	struct pollfd p[2 + VTSOCK_MAXFWDS + VTSOCK_MAXCONNS];
	int64_t now, wake;

#ifdef __APPLE__
	pthread_setname_np("vsock");
#endif
	uvm_device_thread();
	wake = INT64_MAX;
	now = now_ms();
	for (;;) {
		bool busy = false, rx_intr = false, tx_intr = false;
		int nfds, timeout;

		if (now < sc->accept_after)
			wake = min(wake, sc->accept_after);
		timeout = wake == INT64_MAX ? -1 : wake <= now ? 0 :
			(int)min(wake - now, INT_MAX);
		nfds = build_poll_set(sc, p, now);
		if (poll(p, (nfds_t)nfds, timeout) < 0) {
			if (errno != EINTR && errno != EAGAIN) {
				perror("vsock: poll");
				abort();
			}
			continue;
		}

		pthread_mutex_lock(&sc->io_mtx);
		if (sc->guest_reset) {
			sc->guest_reset = false;
			sc->broken = false;
			handle_guest_reset(sc);
		}
		handle_poll_set(sc, p);
		now = now_ms();
		if (sc->driver_ok && !sc->broken) {
			busy = tx_process(sc);
			busy |= !sc->broken && rx_process(sc, now);
			rx_intr = vq_endchains_need_intr(rxq, 1);
			tx_intr = vq_endchains_need_intr(txq, 1);
			if (sc->broken) {
				fprintf(stderr, "vsock: bad queue, stopped "
					"until the guest resets the device\r\n");
				handle_guest_reset(sc);
			}
		}
		wake = handle_timers(sc, now);
		if (busy) {
			vq_kick_disable(rxq);
			vq_kick_disable(txq);
			wake = now;
		} else if (sc->driver_ok && !sc->broken) {
			if (sc->nr_rsts < VTSOCK_RSTRINGSZ) {
				vq_kick_enable(txq);
				if (vq_has_descs(txq))
					wake = now;
			}
			if (sc->rx_starved) {
				vq_kick_enable(rxq);
				if (vq_has_descs(rxq))
					wake = now;
			}
		}
		pthread_mutex_unlock(&sc->io_mtx);

		/* Without MSI-X both queues share one interrupt. */
		if (rx_intr)
			vq_interrupt(&sc->vssc_vs, rxq);
		if (tx_intr && (!rx_intr || pci_msix_enabled(sc->vssc_vs.vs_pi)))
			vq_interrupt(&sc->vssc_vs, txq);
	}
	return (NULL);
}

/* Called by virtio.c on a virtual CPU's thread */

static void
pci_vtsock_reset(void *vsc)
{
	struct pci_vtsock_softc *sc = vsc;

	DPRINTF("guest resets the device");
	pthread_mutex_lock(&sc->io_mtx);
	vi_reset_dev(&sc->vssc_vs);
	sc->driver_ok = false;
	sc->guest_reset = true;
	pthread_mutex_unlock(&sc->io_mtx);
	kick(sc);
}

/* vssc_mtx is held here, so nothing else changes driver_ok or sets up queues. */
static void
check_driver(struct pci_vtsock_softc *sc)
{
	if (sc->driver_ok ||
	    !(sc->vssc_vs.vs_status & VTCFG_STATUS_DRIVER_OK) ||
	    !vq_ring_ready(&sc->vssc_vqs[VTSOCK_QUEUE_RX]) ||
	    !vq_ring_ready(&sc->vssc_vqs[VTSOCK_QUEUE_TX]))
		return;
	DPRINTF("the guest's driver is up");
	pthread_mutex_lock(&sc->io_mtx);
	sc->driver_ok = true;
	sc->driver_ok_at = now_ms();
	sc->guest_heard = false;
	pthread_mutex_unlock(&sc->io_mtx);
}

static void
pci_vtsock_set_status(void *vsc, uint8_t status)
{
	DPRINTF("guest sets status %#x", status);
	check_driver(vsc);
	kick(vsc);
}

static void
pci_vtsock_notify(void *vsc, UNUSED struct vqueue_info *vq)
{
	check_driver(vsc);
	kick(vsc);
}

static void
pci_vtsock_notify_evt(UNUSED void *vsc, UNUSED struct vqueue_info *vq)
{
	DPRINTF("guest posted event buffers");
}

/* Set up */

static int listen_un(struct sockaddr_un *un)
{
	int fd, rc;

	rc = unlink(un->sun_path);
	if (rc < 0 && errno != ENOENT) {
		perror("Failed to unlink unix socket path");
		return -1;
	}

	fd = socket(AF_UNIX, SOCK_STREAM, 0);
	if (fd < 0) {
		perror("Failed to open unix socket");
		return -1;
	}

	rc = bind(fd, (struct sockaddr *)un, sizeof(*un));
	if (rc < 0) {
		perror("Failed to bind() unix socket");
		return -1;
	}

	rc = listen(fd, SOMAXCONN);
	if (rc < 0) {
		perror("Failed to listen() unix socket");
		return -1;
	}

	/* XXX Any chown/chmod needed? */

	rc = fcntl(fd, F_SETFL, O_NONBLOCK);
	if (rc < 0) {
		perror("O_NONBLOCK failed for unix socket");
		return -1;
	}

	return fd;
}

static int open_connect_socket(struct pci_vtsock_softc *sc)
{
	struct sockaddr_un un;
	int fd, rc;

	assert(sc->connect_fd == -1);

	bzero(&un, sizeof(un));

	un.sun_family = AF_UNIX;
	rc = snprintf(un.sun_path, sizeof(un.sun_path),
		     "%s/"CONNECT_SOCKET_NAME, sc->path);
	if (rc < 0) {
		perror("Failed to format connect socket path");
		return 1;
	}
	DPRINTF("Connect socket is %s", un.sun_path);

	fd = listen_un(&un);
	if (fd < 0) {
		fprintf(stderr, "failed to open connect socket\n");
		return 1;
	}

	sc->connect_fd = fd;

	DPRINTF("Connect socket %s is fd %d", un.sun_path, fd);

	return 0;
}

static int open_one_forward_socket(struct pci_vtsock_softc *sc, uint32_t port)
{
	struct sockaddr_un un, sl;
	struct pci_vtsock_forward *fwd;
	int fd, rc;

	if (sc->nr_fwds == VTSOCK_MAXFWDS)  {
		fprintf(stderr, "Too many forwards\n");
		return 1;
	}

	fwd = &sc->fwds[sc->nr_fwds++];
	assert(fwd->listen_fd == -1);

	bzero(&un, sizeof(un));

	un.sun_family = AF_UNIX;
	rc = snprintf(un.sun_path, sizeof(un.sun_path),
		     "%s/"PRIaddr, sc->path, sc->vssc_cfg.guest_cid, port);
	if (rc < 0) {
		perror("Failed to format forward socket path");
		return 1;
	}
	rc = snprintf(sl.sun_path, sizeof(sl.sun_path),
		     "%s/guest."PRIport, sc->path, port);
	if (rc < 0) {
		perror("Failed to format forward socket symlink path");
		return 1;
	}

	rc = unlink(sl.sun_path);
	if (rc < 0 && errno != ENOENT) {
		perror("Failed to unlink forward socket symlink path");
		return 1;
	}

	fd = listen_un(&un);
	if (fd < 0) {
		fprintf(stderr, "Failed to open forward socket\n");
		return 1;
	}

	rc = symlink(&un.sun_path[strlen(sc->path) + 1], sl.sun_path);
	if (rc < 0) {
		perror("Failed to create forward socket symlink\n");
		close(fd);
		return 1;
	}

	fwd->listen_fd = fd;

	fwd->port = port;

	DPRINTF("forwarding port %"PRId32" to the guest", port);

	return 0;
}

static int open_forward_sockets(struct pci_vtsock_softc *sc,
				char *guest_forwards)
{
	char *s = guest_forwards, *e;
	int rc;

	if (!guest_forwards) return 0;

	while (*s != '\0') {
		unsigned long ul;

		rc = 1;
		errno = 0;
		ul = strtoul(s, &e, 0);

		if (errno) {
			fprintf(stderr, "failed to parse forward \"%s\": %s\n",
				s, strerror(errno));
			goto err;
		}
		if (ul >= UINT32_MAX) {
			fprintf(stderr, "invalid guest port forward %ld\n", ul);
			goto err;
		}

		rc = open_one_forward_socket(sc, (uint32_t)ul);
		if (rc) goto err;

		s = e;
		if (*s == ';') s++;
	}

	rc = 0;
err:
	free(guest_forwards);
	return rc;

}

static char *
copy_up_to_comma(const char *from)
{
	char *comma = strchr(from, ',');
	char *tmp = NULL;
	if (comma == NULL) {
		tmp = strdup(from); /* rest of string */
	} else {
		size_t length = (size_t)(comma - from);
		tmp = strndup(from, length);
	}
	return tmp;
}

static struct pci_vtsock_softc *first;

/* The folder with the "connect" socket, or NULL without a device. */
const char *uvm_vsock_dir(uint32_t *cid);
const char *
uvm_vsock_dir(uint32_t *cid)
{
	if (first == NULL)
		return (NULL);
	*cid = (uint32_t)first->vssc_cfg.guest_cid;
	return (first->path);
}

static int
pci_vtsock_init(struct pci_devinst *pi, char *opts)
{
	uint64_t guest_cid = VMADDR_CID_ANY;
	char *path = NULL;
	char *guest_forwards = NULL;
	struct pci_vtsock_softc *sc;
	struct sockaddr_un un;
	struct rlimit nofile;
	int i, pipefds[2];

	pci_vtsock_debug = getenv("UVM_VMM_VSOCK_DEBUG") != NULL;

	if (opts == NULL) {
		printf("virtio-sock: configuration required\n");
		return (1);
	}

	while (1) {
		char *next;
		if (! opts)
			break;
		next = strchr(opts, ',');
		if (next)
			next[0] = '\0';
		if (strncmp(opts, "guest_cid=", 10) == 0) {
			int tmp = atoi(&opts[10]);
			if (tmp <= 0) {
				fprintf(stderr, "bad guest cid: %s\r\n", opts);
				return 1;
			}
			guest_cid = (uint32_t)tmp;
		} else if (strncmp(opts, "path=", 5) == 0) {
			path = copy_up_to_comma(opts + 5);
		} else if (strncmp(opts, "guest_forwards=", 15) == 0) {
			guest_forwards = copy_up_to_comma(opts + 15);
		} else {
			fprintf(stderr, "invalid option: %s\r\n", opts);
			return 1;
		}

		if (! next)
			break;
		opts = &next[1];
	}
	if (guest_cid == VMADDR_CID_ANY || path == NULL) {
		fprintf(stderr, "guest_cid and path options are both required.\n");
		return 1;
	}

	if (guest_cid <= VMADDR_CID_HOST || guest_cid >= VMADDR_CID_MAX) {
		fprintf(stderr, "invalid guest_cid "PRIcid"\n", guest_cid);
		return 1;
	}

	/*
	 * We need to be able to construct socket paths of the form
	 * "%08x.%08x" cid,port.
	 */
	if (strlen(path) + sizeof("/00000000.00000000") > sizeof(un.sun_path)) {
		printf("virtio-sock: path too long\n");
		return (1);
	}

	/* XXX confirm path exists and is a directory */

	fprintf(stderr, "vsock init %d:%d = %s, guest_cid = "PRIcid"\n\r",
		pi->pi_slot, pi->pi_func, path, guest_cid);

	sc = calloc(1, sizeof(struct pci_vtsock_softc));

	TAILQ_INIT(&sc->conns);
	sc->next_port = 0xffff;

	sc->nr_fwds = 0;
	for (i = 0; i < VTSOCK_MAXFWDS; i++) {
		struct pci_vtsock_forward *fwd = &sc->fwds[i];
		fwd->listen_fd = -1;
	}

	pthread_mutex_init(&sc->vssc_mtx, NULL);
	pthread_mutex_init(&sc->io_mtx, NULL);

	sc->path = path;

	/* init virtio softc and virtqueues */
	vi_softc_linkup(&sc->vssc_vs, &vtsock_vi_consts, sc, pi, sc->vssc_vqs);
	sc->vssc_vs.vs_mtx = &sc->vssc_mtx;

	sc->vssc_vqs[VTSOCK_QUEUE_RX].vq_qsize = VTSOCK_RINGSZ;
	sc->vssc_vqs[VTSOCK_QUEUE_RX].vq_notify = pci_vtsock_notify;

	sc->vssc_vqs[VTSOCK_QUEUE_TX].vq_qsize = VTSOCK_RINGSZ;
	sc->vssc_vqs[VTSOCK_QUEUE_TX].vq_notify = pci_vtsock_notify;

	/* Unused, make it small */
	sc->vssc_vqs[VTSOCK_QUEUE_EVT].vq_qsize = 4;
	sc->vssc_vqs[VTSOCK_QUEUE_EVT].vq_notify = pci_vtsock_notify_evt;

	/* setup virtio sock config space */
	sc->vssc_cfg.guest_cid = guest_cid;

	/*
	 * Should we move some of this into virtio.c?  Could
	 * have the device, class, and subdev_0 as fields in
	 * the virtio constants structure.
	 */
	pci_set_cfgdata16(pi, PCIR_DEVICE, VIRTIO_DEV_SOCK);
	pci_set_cfgdata16(pi, PCIR_VENDOR, VIRTIO_VENDOR);
	pci_set_cfgdata8(pi, PCIR_REVID, 0 /*LEGACY 1*/);
	pci_set_cfgdata8(pi, PCIR_CLASS, PCIC_NETWORK);
	pci_set_cfgdata16(pi, PCIR_SUBDEV_0, VIRTIO_TYPE_SOCK);
	pci_set_cfgdata16(pi, PCIR_SUBVEND_0, VIRTIO_VENDOR);

	/* No MSI-X, or macOS reads guest_cid from the wrong place: see virtio.h. */
	if (vi_intr_init(&sc->vssc_vs, 1, 0))
		return (1);
	vi_set_io_bar(&sc->vssc_vs, 0);

	sc->connect_fd = -1;
	if (open_connect_socket(sc))
		return (1);

	if (open_forward_sockets(sc, guest_forwards))
		return (1);

	/* macOS lets a process open only 256 files unless it asks for more. */
	if (getrlimit(RLIMIT_NOFILE, &nofile) == 0 &&
	    nofile.rlim_cur < 2 * VTSOCK_MAXCONNS) {
		nofile.rlim_cur = min(nofile.rlim_max, 2 * VTSOCK_MAXCONNS);
		(void)setrlimit(RLIMIT_NOFILE, &nofile);
	}

	if (pipe(pipefds))
		return (1);
	sc->wake_fd = pipefds[0];
	sc->kick_fd = pipefds[1];
	if (set_nonblock(sc->wake_fd) < 0 || set_nonblock(sc->kick_fd) < 0)
		return (1);

	if (pthread_create(&sc->thread, NULL, pci_vtsock_thread, sc))
		return (1);
	if (first == NULL)
		first = sc;

	return (0);
}

static int
pci_vtsock_cfgwrite(UNUSED void *vsc, int offset, UNUSED int size,
	UNUSED uint32_t value)
{
	DPRINTF("vtsock: write to readonly reg %d", offset);
	return (1);
}

static int
pci_vtsock_cfgread(void *vsc, int offset, int size, uint32_t *retval)
{
	struct pci_vtsock_softc *sc = vsc;
	void *ptr;

	DPRINTF("vtsock: %d byte read pci reg %d", size, offset);

	/* our caller has already verified offset and size */
	ptr = (uint8_t *)&sc->vssc_cfg + offset;
	memcpy(retval, ptr, size);
	return (0);
}

static struct pci_devemu pci_de_vsock = {
	.pe_emu =	"virtio-sock",
	.pe_init =	pci_vtsock_init,
	.pe_barwrite =	vi_pci_write,
	.pe_barread =	vi_pci_read
};
PCI_EMUL_SET(pci_de_vsock);
