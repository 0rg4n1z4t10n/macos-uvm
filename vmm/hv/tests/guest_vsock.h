#pragma once
/*
 * A guest with a virtio-vsock driver and sockets that keep the rules of XNU's
 * vsock domain (bsd/kern/vsock_domain.c in xnu-11417): how it finds the socket
 * for a message, when it answers, drops or resets, and its credit accounting.
 */
#include <testvm.h>

#define G_ANY 0xffffffffu
#define G_HIWAT (512 * 1024)
#define G_MAX_PACKET 65536

struct vsock_hdr {
	uint64_t src_cid, dst_cid;
	uint32_t src_port, dst_port, len;
	uint16_t type, op;
	uint32_t flags, buf_alloc, fwd_cnt;
} __attribute__((packed));

enum { OP_REQUEST = 1, OP_RESPONSE, OP_RST, OP_SHUTDOWN, OP_RW,
       OP_CREDIT_UPDATE, OP_CREDIT_REQUEST };

struct guest_cfg {
	int rx_bufs;		/* RX buffers posted */
	uint32_t rx_size;	/* of each, with the header */
	bool rx_split;		/* the header in a descriptor of its own */
	uint32_t tx_seg;	/* payload bytes per TX descriptor */
	int register_delay_ms;	/* from posting RX buffers to registering with
				 * the vsock domain; -1: never */
	int irq_delay_us;	/* a slow guest */
	enum irq_mode irq_mode;
	uint16_t ring;		/* RX and TX queue size, 0: the device's */
	bool indirect;		/* indirect descriptors on TX and RX */
};
extern struct guest_cfg guest_default;

struct gsock;

void guest_init(struct vm_dev *d);
void guest_driver_start(const struct guest_cfg *cfg);
/* Device reset with everything open, as a reboot does it. */
void guest_driver_reset(void);

struct gsock *g_listen(uint32_t port, int backlog);
struct gsock *g_accept(struct gsock *l);
struct gsock *g_connect(uint32_t host_port, int *err);
/* Bytes sent, or -1 once the connection can't take more. */
long g_send(struct gsock *s, const void *buf, size_t len);
long g_recv(struct gsock *s, void *buf, size_t len);
void g_shutdown_send(struct gsock *s);
void g_close(struct gsock *s);

/* Puts anything at all on the TX queue. */
bool guest_raw_tx(const struct gseg *seg, int n);
void guest_raw_msg(struct vsock_hdr h, const void *data, size_t len);

struct guest_stats {
	unsigned long requests, dropped, resets_in, credit_updates_in, rx_msgs,
		tx_msgs, unexpected;
};
extern struct guest_stats guest_stats;
extern uint32_t guest_cid;
extern struct gvq guest_rxq, guest_txq, guest_evq;
