#include "guest_vsock.h"
#include <errno.h>
#include <pthread.h>
#include <string.h>
#include <unistd.h>

#define NTX 128
#define TX_SLOT (64 * 1024 + 4096)
#define MAX_RX 256

struct gaddr { uint32_t cid, port; };

enum gstate { G_IDLE, G_LISTENING, G_CONNECTING, G_CONNECTED, G_DISCONNECTED };

struct gsock {
	struct gsock *next, *anext;	/* bound list; accept queue */
	bool bound;
	enum gstate state;
	struct gaddr local, remote;
	pthread_cond_t cond;
	bool cant_send, cant_recv;
	int error;
	uint8_t *rcv;
	size_t rcv_head, rcv_len;
	uint32_t fwd_cnt, tx_cnt, peer_buf_alloc, peer_fwd_cnt;
	uint32_t last_buf_alloc, last_fwd_cnt;
	int backlog, qlen;
	struct gsock *aq;
};

struct txmsg {
	struct txmsg *next;
	struct vsock_hdr h;
	uint8_t data[];
};

const struct guest_cfg guest_default = {
	.rx_bufs = 64, .rx_size = 4096, .tx_seg = 4096, .irq_mode = IRQ_MSI,
};
struct guest_stats guest_stats;
uint32_t guest_cid;
struct gvq guest_rxq, guest_txq, guest_evq;

static struct vm_dev *dev;
static struct guest_cfg cfg;
static pthread_mutex_t G = PTHREAD_MUTEX_INITIALIZER;
static struct gsock *bound;
static bool registered, up;
static uint32_t last_port = 49152;
static uint64_t rx_mem, tx_mem;
static int tx_free[NTX], nr_tx_free;
static struct txmsg *tx_head, **tx_tail = &tx_head;
static pthread_t irq_thread;
static bool irq_running;

/* Driver, G held */

static void
tx_flush(void)
{
	bool added = false;

	if (!up)
		return;
	while (tx_head != NULL && nr_tx_free > 0) {
		struct txmsg *m = tx_head;
		struct gseg seg[130];
		int slot = tx_free[nr_tx_free - 1], n = 0;
		uint64_t at = tx_mem + (uint64_t)slot * TX_SLOT;

		memcpy(vm_ram + at, &m->h, sizeof(m->h));
		seg[n++] = (struct gseg) { at, sizeof(m->h), false };
		at += 256;
		memcpy(vm_ram + at, m->data, m->h.len);
		for (uint32_t off = 0; off < m->h.len; off += cfg.tx_seg)
			seg[n++] = (struct gseg) { at + off,
				min(cfg.tx_seg, m->h.len - off), false };
		if (!gvq_add(&guest_txq, seg, n, (void *)(uintptr_t)(slot + 1)))
			break;
		nr_tx_free--;
		added = true;
		tx_head = m->next;
		if (tx_head == NULL)
			tx_tail = &tx_head;
		free(m);
	}
	if (added)
		gvq_kick(&guest_txq);
}

static void
put_message(struct gaddr src, struct gaddr dst, uint16_t op, uint32_t flags,
	    uint32_t buf_alloc, uint32_t fwd_cnt, const void *data, size_t len)
{
	struct txmsg *m = malloc(sizeof(*m) + len);

	m->next = NULL;
	m->h = (struct vsock_hdr) {
		.src_cid = src.cid, .src_port = src.port,
		.dst_cid = dst.cid, .dst_port = dst.port,
		.len = (uint32_t)len, .type = 1, .op = op, .flags = flags,
		.buf_alloc = buf_alloc, .fwd_cnt = fwd_cnt,
	};
	if (len > 0)
		memcpy(m->data, data, len);
	*tx_tail = m;
	tx_tail = &m->next;
	STAT_ADD(guest_stats.tx_msgs, 1);
	tx_flush();
}

static void
rx_post(int i)
{
	uint64_t at = rx_mem + (uint64_t)i * TX_SLOT;
	struct gseg seg[2] = { { at, cfg.rx_size, true } };
	int n = 1;

	if (cfg.rx_split) {
		seg[0].len = sizeof(struct vsock_hdr);
		seg[1] = (struct gseg) { at + 512,
			cfg.rx_size - (uint32_t)sizeof(struct vsock_hdr), true };
		n = 2;
	}
	CHECK(gvq_add(&guest_rxq, seg, n, (void *)(uintptr_t)(i + 1)));
}

/* Sockets, G held */

static void
sock_send_op(struct gsock *s, uint16_t op, uint32_t flags, const void *data,
	     size_t len)
{
	struct gaddr src = s->local;

	if (s->remote.port == G_ANY)
		return;
	if (src.cid == G_ANY)
		src.cid = guest_cid;
	s->last_buf_alloc = G_HIWAT;
	s->last_fwd_cnt = s->fwd_cnt;
	put_message(src, s->remote, op, flags, G_HIWAT, s->fwd_cnt, data, len);
}

static void
reset_address(struct gaddr src, struct gaddr dst)
{
	if (!registered) {
		STAT_ADD(guest_stats.dropped, 1);	/* ENODEV, and nobody hears of it */
		return;
	}
	put_message(src, dst, OP_RST, 0, 0, 0, NULL, 0);
}

static void
unbind(struct gsock *s)
{
	struct gsock **p;

	for (p = &bound; *p != NULL; p = &(*p)->next)
		if (*p == s) {
			*p = s->next;
			break;
		}
	s->bound = false;
	s->state = G_DISCONNECTED;
	s->cant_send = s->cant_recv = true;
	pthread_cond_broadcast(&s->cond);
}

static bool
bind_free(struct gsock *s, struct gaddr l, struct gaddr r)
{
	bool check_remote = r.port != G_ANY;

	for (struct gsock *o = bound; o != NULL; o = o->next)
		if (o->local.port == l.port && (!check_remote ||
		    (o->remote.cid == r.cid && o->remote.port == r.port)))
			return (false);
	s->local = l;
	s->remote = r;
	s->bound = true;
	s->next = bound;
	bound = s;
	return (true);
}

static struct gsock *
sock_new(void)
{
	struct gsock *s = calloc(1, sizeof(*s));

	pthread_cond_init(&s->cond, NULL);
	s->rcv = malloc(G_HIWAT);
	s->local = s->remote = (struct gaddr) { G_ANY, G_ANY };
	return (s);
}

static uint32_t
peer_space(const struct gsock *s)
{
	return (s->peer_buf_alloc - (s->tx_cnt - s->peer_fwd_cnt));
}

static void
message_in(const struct vsock_hdr *h, const uint8_t *data)
{
	struct gaddr src = { (uint32_t)h->src_cid, h->src_port };
	struct gaddr dst = { (uint32_t)h->dst_cid, h->dst_port };
	struct gsock *s, *match = NULL, *n, **p;

	STAT_ADD(guest_stats.rx_msgs, 1);
	STAT_ADD(guest_stats.requests, h->op == OP_REQUEST);
	STAT_ADD(guest_stats.resets_in, h->op == OP_RST);
	STAT_ADD(guest_stats.credit_updates_in, h->op == OP_CREDIT_UPDATE);

	/* XNU has no vsock sockets before the driver has registered. */
	for (s = registered ? bound : NULL; s != NULL; s = s->next) {
		if ((s->state == G_CONNECTED || s->state == G_CONNECTING) &&
		    s->local.cid == dst.cid && s->local.port == dst.port &&
		    s->remote.port == src.port)
			break;
		if ((s->local.cid == dst.cid || s->local.cid == G_ANY) &&
		    s->local.port == dst.port)
			match = s;
	}
	if (s == NULL)
		s = match;
	if (s == NULL) {
		if (h->op != OP_RST)
			reset_address(dst, src);
		return;
	}

	s->peer_buf_alloc = h->buf_alloc;
	s->peer_fwd_cnt = h->fwd_cnt;
	pthread_cond_broadcast(&s->cond);

	if (h->op == OP_CREDIT_REQUEST) {
		sock_send_op(s, OP_CREDIT_UPDATE, 0, NULL, 0);
		return;
	}
	if (h->op == OP_CREDIT_UPDATE)
		return;

	switch (s->state) {
	case G_CONNECTED:
		switch (h->op) {
		case OP_SHUTDOWN:
			if (h->flags & 1)
				s->cant_send = true;
			if (h->flags & 2)
				s->cant_recv = true;
			break;
		case OP_RW:
			/* The host must keep within the credit it was given. */
			CHECK(s->rcv_len + h->len <= G_HIWAT);
			for (uint32_t off = 0; off < h->len;) {
				size_t tail = (s->rcv_head + s->rcv_len) % G_HIWAT;
				size_t c = min((size_t)(h->len - off), G_HIWAT - tail);
				memcpy(s->rcv + tail, data + off, c);
				s->rcv_len += c;
				off += (uint32_t)c;
			}
			break;
		case OP_RST:
			unbind(s);
			break;
		default:
			STAT_ADD(guest_stats.unexpected, 1);
			break;
		}
		break;
	case G_CONNECTING:
		if (h->op == OP_RESPONSE) {
			s->state = G_CONNECTED;
		} else {
			s->error = h->op == OP_RST ? EAGAIN : ENOTSUP;
			unbind(s);
			sock_send_op(s, OP_RST, 0, NULL, 0);
		}
		break;
	case G_LISTENING:
		if (h->op != OP_REQUEST || s->qlen >= s->backlog) {
			reset_address(dst, src);
			break;
		}
		n = sock_new();
		if (!bind_free(n, dst, src)) {
			free(n->rcv);
			free(n);
			reset_address(dst, src);
			break;
		}
		n->state = G_CONNECTED;
		sock_send_op(n, OP_RESPONSE, 0, NULL, 0);
		for (p = &s->aq; *p != NULL; p = &(*p)->anext)
			;
		*p = n;
		s->qlen++;
		break;
	default:
		CHECK(!"bound socket in a strange state");
	}
	pthread_cond_broadcast(&s->cond);
}

static void *
irq_main(void *arg)
{
	static uint8_t buf[TX_SLOT];
	uint32_t len;
	uintptr_t t;

	while (vm_irq_wait(dev)) {
		if (cfg.irq_delay_us > 0)
			usleep((useconds_t)cfg.irq_delay_us);
		pthread_mutex_lock(&G);
		gvq_intr(&guest_rxq, false);
		gvq_intr(&guest_txq, false);
again:
		while ((t = (uintptr_t)gvq_get(&guest_rxq, &len)) != 0) {
			uint64_t at = rx_mem + (t - 1) * TX_SLOT;
			struct vsock_hdr h;

			CHECK(len >= sizeof(h) && len <= cfg.rx_size);
			memcpy(&h, vm_ram + at, sizeof(h));
			CHECK(h.len == len - sizeof(h));
			CHECK(h.dst_cid == guest_cid || h.op == OP_RST);
			memcpy(buf, vm_ram + at + (cfg.rx_split ? 512 : sizeof(h)), h.len);
			memset(vm_ram + at, 0xdb, 4096);
			rx_post((int)t - 1);
			message_in(&h, buf);
		}
		gvq_kick(&guest_rxq);
		while ((t = (uintptr_t)gvq_get(&guest_txq, &len)) != 0)
			if (t <= NTX)
				tx_free[nr_tx_free++] = (int)t - 1;
		tx_flush();
		gvq_intr(&guest_rxq, true);
		gvq_intr(&guest_txq, true);
		if (gvq_pending(&guest_rxq) || gvq_pending(&guest_txq))
			goto again;
		pthread_mutex_unlock(&G);
	}
	return (NULL);
}

/* Driver life cycle */

void
guest_init(struct vm_dev *d)
{
	dev = d;
	rx_mem = vm_alloc((size_t)MAX_RX * TX_SLOT);
	tx_mem = vm_alloc((size_t)NTX * TX_SLOT);
}

void
guest_driver_start(const struct guest_cfg *c)
{
	/* macOS takes the MSI-X layout from the capability alone. */
	int cfg_off = dev->pi.pi_msix.table != NULL ? VTCFG_R_CFG1 : VTCFG_R_CFG0;

	pthread_mutex_lock(&G);
	cfg = *c;
	vm_irq_mode(dev, c->irq_mode);
	pthread_mutex_unlock(&G);

	vio_write(dev, VTCFG_R_STATUS, 1, 0);
	vio_write(dev, VTCFG_R_STATUS, 1, VTCFG_STATUS_ACK);
	vio_write(dev, VTCFG_R_STATUS, 1, VTCFG_STATUS_ACK | VTCFG_STATUS_DRIVER);
	vio_write(dev, VTCFG_R_GUESTCAP, 4, vio_read(dev, VTCFG_R_HOSTCAP, 4) & 0);
	guest_cid = vio_read(dev, cfg_off, 4);

	pthread_mutex_lock(&G);
	gvq_setup(&guest_rxq, dev, 0);
	gvq_setup(&guest_txq, dev, 1);
	gvq_setup(&guest_evq, dev, 2);
	for (nr_tx_free = 0; nr_tx_free < NTX; nr_tx_free++)
		tx_free[nr_tx_free] = nr_tx_free;
	vm_irq_shutdown(dev, false);
	CHECK(pthread_create(&irq_thread, NULL, irq_main, NULL) == 0);
	irq_running = up = true;
	tx_flush();
	vio_write(dev, VTCFG_R_STATUS, 1, VTCFG_STATUS_ACK |
		  VTCFG_STATUS_DRIVER | VTCFG_STATUS_DRIVER_OK);
	for (int i = 0; i < cfg.rx_bufs; i++)
		rx_post(i);
	gvq_kick(&guest_rxq);
	pthread_mutex_unlock(&G);

	if (c->register_delay_ms < 0)
		return;
	if (c->register_delay_ms > 0)
		msleep(c->register_delay_ms);
	pthread_mutex_lock(&G);
	registered = true;
	pthread_mutex_unlock(&G);
}

void
guest_driver_reset(void)
{
	struct txmsg *m;
	struct gsock *s, *next;

	vio_write(dev, VTCFG_R_STATUS, 1, 0);
	/* From here on the device must leave the guest's memory alone. */
	if (irq_running) {
		vm_irq_shutdown(dev, true);
		pthread_join(irq_thread, NULL);
		irq_running = false;
	}
	pthread_mutex_lock(&G);
	up = false;
	memset(vm_ram + guest_rxq.gpa, 0xa5, guest_rxq.bytes);
	memset(vm_ram + guest_txq.gpa, 0xa5, guest_txq.bytes);
	memset(vm_ram + rx_mem, 0xa5, (size_t)MAX_RX * TX_SLOT);
	msleep(20);
	for (size_t i = 0; i < guest_rxq.bytes; i++)
		CHECK(vm_ram[guest_rxq.gpa + i] == 0xa5);
	for (size_t i = 0; i < guest_txq.bytes; i++)
		CHECK(vm_ram[guest_txq.gpa + i] == 0xa5);
	for (size_t i = 0; i < (size_t)MAX_RX * TX_SLOT; i += 37)
		CHECK(vm_ram[rx_mem + i] == 0xa5);

	registered = false;
	while ((m = tx_head) != NULL) {
		tx_head = m->next;
		free(m);
	}
	tx_tail = &tx_head;
	for (s = bound; s != NULL; s = next) {
		next = s->next;
		if (s->state != G_LISTENING)
			unbind(s);
	}
	pthread_mutex_unlock(&G);
}

bool
guest_raw_tx(const struct gseg *seg, int n)
{
	bool ok;

	pthread_mutex_lock(&G);
	ok = gvq_add(&guest_txq, seg, n, (void *)(uintptr_t)(NTX + 1));
	if (ok)
		gvq_kick(&guest_txq);
	pthread_mutex_unlock(&G);
	return (ok);
}

void
guest_raw_msg(struct vsock_hdr h, const void *data, size_t len)
{
	struct txmsg *m = malloc(sizeof(*m) + len);

	m->next = NULL;
	m->h = h;
	if (len > 0)
		memcpy(m->data, data, len);
	pthread_mutex_lock(&G);
	*tx_tail = m;
	tx_tail = &m->next;
	tx_flush();
	pthread_mutex_unlock(&G);
}

/* System calls */

struct gsock *
g_listen(uint32_t port, int backlog)
{
	struct gsock *s = sock_new();

	pthread_mutex_lock(&G);
	CHECK(bind_free(s, (struct gaddr) { G_ANY, port },
			(struct gaddr) { G_ANY, G_ANY }));
	s->state = G_LISTENING;
	s->backlog = backlog;
	pthread_mutex_unlock(&G);
	return (s);
}

struct gsock *
g_accept(struct gsock *l)
{
	struct gsock *s;

	pthread_mutex_lock(&G);
	while (l->aq == NULL && l->state == G_LISTENING)
		pthread_cond_wait(&l->cond, &G);
	s = l->aq;
	if (s != NULL) {
		l->aq = s->anext;
		l->qlen--;
	}
	pthread_mutex_unlock(&G);
	return (s);
}

struct gsock *
g_connect(uint32_t host_port, int *err)
{
	struct gsock *s = sock_new();
	struct gaddr remote = { 2, host_port };

	pthread_mutex_lock(&G);
	do
		last_port++;
	while (!bind_free(s, (struct gaddr) { guest_cid, last_port }, remote));
	s->state = G_CONNECTING;
	sock_send_op(s, OP_REQUEST, 0, NULL, 0);
	while (s->state == G_CONNECTING)
		pthread_cond_wait(&s->cond, &G);
	*err = s->error;
	if (s->state != G_CONNECTED && s->error == 0)
		*err = ECONNRESET;
	pthread_mutex_unlock(&G);
	return (s);
}

long
g_send(struct gsock *s, const void *buf, size_t len)
{
	size_t done = 0;

	pthread_mutex_lock(&G);
	while (done < len) {
		size_t c = min(len - done, (size_t)G_MAX_PACKET);

		while (s->state == G_CONNECTED && !s->cant_send && c > peer_space(s)) {
			sock_send_op(s, OP_CREDIT_REQUEST, 0, NULL, 0);
			pthread_cond_wait(&s->cond, &G);
		}
		if (s->state != G_CONNECTED || s->cant_send)
			break;
		sock_send_op(s, OP_RW, 0, (const char *)buf + done, c);
		s->tx_cnt += (uint32_t)c;
		done += c;
	}
	pthread_mutex_unlock(&G);
	return (done == len ? (long)len : -1);
}

long
g_recv(struct gsock *s, void *buf, size_t len)
{
	size_t c;

	pthread_mutex_lock(&G);
	while (s->rcv_len == 0 && !s->cant_recv)
		pthread_cond_wait(&s->cond, &G);
	c = min(min(len, s->rcv_len), G_HIWAT - s->rcv_head);
	memcpy(buf, s->rcv + s->rcv_head, c);
	s->rcv_head = (s->rcv_head + c) % G_HIWAT;
	s->rcv_len -= c;
	s->fwd_cnt += (uint32_t)c;
	if (s->state == G_CONNECTED &&
	    s->fwd_cnt - s->last_fwd_cnt + G_MAX_PACKET >= s->last_buf_alloc)
		sock_send_op(s, OP_CREDIT_UPDATE, 0, NULL, 0);
	pthread_mutex_unlock(&G);
	return ((long)c);
}

void
g_shutdown_send(struct gsock *s)
{
	pthread_mutex_lock(&G);
	if (s->state == G_CONNECTED) {
		s->cant_send = true;
		sock_send_op(s, OP_SHUTDOWN, 2, NULL, 0);
	}
	pthread_mutex_unlock(&G);
}

void
g_close(struct gsock *s)
{
	pthread_mutex_lock(&G);
	if (s->bound) {
		bool tell = s->state != G_LISTENING;

		unbind(s);
		if (tell)
			sock_send_op(s, OP_RST, 0, NULL, 0);
	}
	pthread_mutex_unlock(&G);
	pthread_cond_destroy(&s->cond);
	free(s->rcv);
	free(s);
}
