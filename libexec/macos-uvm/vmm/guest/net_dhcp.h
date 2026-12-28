#ifndef UVM_NET_DHCP_H
#define UVM_NET_DHCP_H

#include <stddef.h>
#include <stdint.h>

#define NET_MAX_DNS 4
#define NET_FRAME_MAX 1600

enum dhcp_mode { DHCP_ACQUIRE, DHCP_RENEW, DHCP_REBIND };
enum dhcp_result { DHCP_IO_ERROR = -2, DHCP_NAK = -1, DHCP_TIMEOUT = 0, DHCP_OK = 1 };

/* Addresses are kept in network byte order. */
struct net_lease {
    uint32_t addr, mask, router, server;
    uint32_t dns[NET_MAX_DNS];
    int ndns;
    uint32_t seconds, renew, rebind;
    uint8_t server_mac[6];
    char search[256];
};

/* recv returns a frame's length, 0 after timeout_ms without one, or -1. */
struct net_io {
    void *ctx;
    int (*send)(void *ctx, const uint8_t *frame, size_t len);
    int (*recv)(void *ctx, uint8_t *frame, size_t cap, int timeout_ms);
};

uint64_t net_now_us(void);
uint32_t net_random(void);

/* lease holds the current lease for DHCP_RENEW and DHCP_REBIND, and the new one after DHCP_OK. */
enum dhcp_result dhcp_run(const struct net_io *io, const uint8_t mac[6], enum dhcp_mode mode,
                          struct net_lease *lease, uint64_t deadline_us);

/* A classic BPF program (struct bpf_insn) that passes unfragmented UDP to port 68. */
#define DHCP_FILTER_LEN 11
struct filter_insn {
    uint16_t code;
    uint8_t jt, jf;
    uint32_t k;
};
extern const struct filter_insn dhcp_filter[DHCP_FILTER_LEN];

/* Steps through what read() returned from a BPF device; NULL at the end. */
const uint8_t *bpf_next_frame(const uint8_t *buf, size_t len, size_t *off, size_t *frame_len);

#endif
