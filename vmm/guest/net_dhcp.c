#include "net_dhcp.h"
#include "uvm.h"

#include <stdlib.h>
#include <string.h>
#include <time.h>
#ifndef __APPLE__
#include <sys/random.h>
#endif

enum {
    ETH = 14, IP = 20, UDP = 8, BOOTP = 236, COOKIE = 4,
    BOOTP_MIN = 300,
    OPT_MASK = 1, OPT_ROUTER = 3, OPT_DNS = 6, OPT_DOMAIN = 15, OPT_REQ_ADDR = 50, OPT_LEASE = 51,
    OPT_TYPE = 53, OPT_SERVER = 54, OPT_PARAMS = 55, OPT_MAX_SIZE = 57, OPT_T1 = 58, OPT_T2 = 59,
    OPT_CLIENT_ID = 61, OPT_SEARCH = 119, OPT_END = 255,
    MSG_DISCOVER = 1, MSG_OFFER = 2, MSG_REQUEST = 3, MSG_ACK = 5, MSG_NAK = 6,
    FIRST_RETRY_MS = 50, LAST_RETRY_MS = 4000, RENEW_RETRY_MS = 2000, RENEW_LAST_RETRY_MS = 60000,
    REQUEST_TRIES = 5,
};

static const uint8_t cookie[4] = { 99, 130, 83, 99 };
static const uint8_t broadcast_mac[6] = { 255, 255, 255, 255, 255, 255 };

const struct filter_insn dhcp_filter[DHCP_FILTER_LEN] = {
    { 0x28, 0, 0, 12 },         /* ldh [12]: Ethernet type */
    { 0x15, 0, 8, 0x0800 },
    { 0x30, 0, 0, 23 },         /* ldb [23]: IP protocol */
    { 0x15, 0, 6, 17 },
    { 0x28, 0, 0, 20 },         /* ldh [20]: fragment offset */
    { 0x45, 4, 0, 0x1fff },
    { 0xb1, 0, 0, 14 },         /* ldxb 4*([14]&0xf): IP header length */
    { 0x48, 0, 0, 16 },         /* ldh [x + 16]: UDP destination port */
    { 0x15, 0, 1, 68 },
    { 0x06, 0, 0, 0xffffffff },
    { 0x06, 0, 0, 0 },
};

struct reply {
    int type;
    struct net_lease lease;
};

uint64_t net_now_us(void)
{
#if UVM_OLD
    return uptime_ns() / 1000;
#else
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000 + (uint64_t)ts.tv_nsec / 1000;
#endif
}

uint32_t net_random(void)
{
    uint32_t v = 0;
#ifdef __APPLE__
    arc4random_buf(&v, sizeof v);
#else
    if (getrandom(&v, sizeof v, 0) != sizeof v)
        v = (uint32_t)net_now_us();
#endif
    return v;
}

static void put16(uint8_t *p, unsigned v) { p[0] = (uint8_t)(v >> 8); p[1] = (uint8_t)v; }
static unsigned get16(const uint8_t *p) { return (unsigned)p[0] << 8 | p[1]; }
static uint32_t get32(const uint8_t *p) { return (uint32_t)get16(p) << 16 | get16(p + 2); }

static uint32_t sum16(uint32_t sum, const uint8_t *p, size_t len)
{
    for (; len > 1; p += 2, len -= 2)
        sum += get16(p);
    return len ? sum + ((uint32_t)p[0] << 8) : sum;
}

static unsigned fold(uint32_t sum)
{
    while (sum >> 16)
        sum = (sum & 0xffff) + (sum >> 16);
    return ~sum & 0xffff;
}

static uint8_t *option(uint8_t *p, int code, const void *data, size_t len)
{
    *p++ = (uint8_t)code;
    *p++ = (uint8_t)len;
    memcpy(p, data, len);
    return p + len;
}

static size_t build(uint8_t *frame, const uint8_t mac[6], uint32_t xid, unsigned secs, int type,
                    enum dhcp_mode mode, const struct net_lease *l)
{
    static const uint8_t params[] = { OPT_MASK, OPT_ROUTER, OPT_DNS, OPT_DOMAIN, OPT_LEASE,
                                      OPT_SERVER, OPT_T1, OPT_T2, OPT_SEARCH };
    const uint32_t any = 0, all = 0xffffffff;
    memset(frame, 0, ETH + IP + UDP + BOOTP_MIN);

    uint8_t *ip = frame + ETH, *udp = ip + IP, *b = udp + UDP;
    int unicast = mode == DHCP_RENEW;
    memcpy(frame, unicast ? l->server_mac : broadcast_mac, 6);
    memcpy(frame + 6, mac, 6);
    put16(frame + 12, 0x0800);

    b[0] = 1;
    b[1] = 1;
    b[2] = 6;
    memcpy(b + 4, &xid, 4);
    put16(b + 8, secs);
    if (mode != DHCP_ACQUIRE)
        memcpy(b + 12, &l->addr, 4);
    memcpy(b + 28, mac, 6);
    memcpy(b + BOOTP, cookie, 4);

    uint8_t *p = b + BOOTP + COOKIE;
    uint8_t t = (uint8_t)type, id[7] = { 1 }, size[2];
    p = option(p, OPT_TYPE, &t, 1);
    memcpy(id + 1, mac, 6);
    p = option(p, OPT_CLIENT_ID, id, sizeof id);
    put16(size, 1500);
    p = option(p, OPT_MAX_SIZE, size, 2);
    p = option(p, OPT_PARAMS, params, sizeof params);
    if (type == MSG_REQUEST && mode == DHCP_ACQUIRE) {
        p = option(p, OPT_REQ_ADDR, &l->addr, 4);
        p = option(p, OPT_SERVER, &l->server, 4);
    }
    *p++ = OPT_END;
    size_t len = (size_t)(p - b) < BOOTP_MIN ? BOOTP_MIN : (size_t)(p - b);

    put16(udp, 68);
    put16(udp + 2, 67);
    put16(udp + 4, (unsigned)(UDP + len));

    ip[0] = 0x45;
    put16(ip + 2, (unsigned)(IP + UDP + len));
    ip[8] = 64;
    ip[9] = 17;
    memcpy(ip + 12, mode == DHCP_ACQUIRE ? &any : &l->addr, 4);
    memcpy(ip + 16, unicast ? &l->server : &all, 4);
    put16(ip + 10, fold(sum16(0, ip, IP)));

    unsigned c = fold(sum16(sum16(17 + UDP + (uint32_t)len, ip + 12, 8), udp, UDP + len));
    put16(udp + 6, c ? c : 0xffff);
    return ETH + IP + UDP + len;
}

/* RFC 3397: a DNS-style list of names, compressed within the option. */
static void parse_search(const uint8_t *d, size_t len, char *out, size_t cap)
{
    size_t pos = 0, n = 0;
    while (pos < len) {
        size_t p = pos, end = 0, start = n;
        int jumps = 0, ok = 0;
        if (n)
            out[n++] = ' ';
        while (p < len) {
            unsigned c = d[p];
            if (c == 0) {
                end = end ? end : p + 1;
                ok = 1;
                break;
            }
            if (c >= 0xc0) {
                if (p + 1 >= len || ++jumps > 16)
                    break;
                end = end ? end : p + 2;
                p = (c & 0x3f) << 8 | d[p + 1];
                continue;
            }
            if (c > 63 || p + 1 + c > len || n + c + 3 > cap)
                break;
            if (n && n > start && out[n - 1] != ' ')
                out[n++] = '.';
            for (unsigned i = 1; i <= c; i++) {
                uint8_t ch = d[p + i];
                if (ch <= ' ' || ch >= 127)
                    goto bad;
                out[n++] = (char)ch;
            }
            p += 1 + c;
        }
    bad:
        if (!ok) {
            out[start] = 0;
            return;
        }
        pos = end;
        if (n + 3 > cap)
            break;
    }
    out[n] = 0;
}

static int plain_name(const uint8_t *d, size_t len)
{
    for (size_t i = 0; i < len; i++)
        if (d[i] <= ' ' || d[i] >= 127)
            return 0;
    return len > 0;
}

static int parse(const uint8_t *f, size_t len, const uint8_t mac[6], uint32_t xid, struct reply *r)
{
    if (len < ETH + IP + UDP + BOOTP + COOKIE || get16(f + 12) != 0x0800)
        return 0;
    if (memcmp(f, mac, 6) && memcmp(f, broadcast_mac, 6))
        return 0;
    const uint8_t *ip = f + ETH;
    size_t ihl = (size_t)(ip[0] & 15) * 4, total = get16(ip + 2);
    if (ip[0] >> 4 != 4 || ihl < IP || ip[9] != 17 || get16(ip + 6) & 0x3fff ||
        total > len - ETH || total < ihl + UDP + BOOTP + COOKIE)
        return 0;
    /* The UDP checksum isn't checked: a virtual NIC may hand over packets whose checksum was
       left for hardware to fill in. */
    const uint8_t *udp = ip + ihl, *b = udp + UDP, *end = ip + total;
    if (get16(udp) != 67 || get16(udp + 2) != 68)
        return 0;
    if (b[0] != 2 || memcmp(b + 4, &xid, 4) || memcmp(b + 28, mac, 6) || memcmp(b + BOOTP, cookie, 4))
        return 0;

    struct net_lease *l = &r->lease;
    memset(r, 0, sizeof *r);
    memcpy(&l->addr, b + 16, 4);
    memcpy(&l->server, ip + 12, 4);
    memcpy(l->server_mac, f + 6, 6);
    l->seconds = 3600;

    for (const uint8_t *p = b + BOOTP + COOKIE; p < end && *p != OPT_END;) {
        if (*p == 0) {
            p++;
            continue;
        }
        if (end - p < 2 || end - p - 2 < p[1])
            break;
        const uint8_t *d = p + 2;
        size_t n = p[1];
        switch (p[0]) {
        case OPT_TYPE:
            if (n == 1)
                r->type = d[0];
            break;
        case OPT_MASK:
            if (n == 4)
                memcpy(&l->mask, d, 4);
            break;
        case OPT_ROUTER:
            if (n >= 4)
                memcpy(&l->router, d, 4);
            break;
        case OPT_SERVER:
            if (n == 4)
                memcpy(&l->server, d, 4);
            break;
        case OPT_DNS:
            for (l->ndns = 0; l->ndns < NET_MAX_DNS && (size_t)l->ndns * 4 + 4 <= n; l->ndns++)
                memcpy(&l->dns[l->ndns], d + l->ndns * 4, 4);
            break;
        case OPT_DOMAIN:
            while (n && d[n - 1] == 0)
                n--;
            if (!l->search[0] && n < sizeof l->search && plain_name(d, n)) {
                memcpy(l->search, d, n);
                l->search[n] = 0;
            }
            break;
        case OPT_SEARCH: {
            char list[sizeof l->search] = "";
            parse_search(d, n, list, sizeof list);
            if (list[0])
                memcpy(l->search, list, sizeof list);
            break;
        }
        case OPT_LEASE:
            if (n == 4)
                l->seconds = get32(d);
            break;
        case OPT_T1:
            if (n == 4)
                l->renew = get32(d);
            break;
        case OPT_T2:
            if (n == 4)
                l->rebind = get32(d);
            break;
        }
        p += 2 + p[1];
    }

    if (l->seconds < 60)
        l->seconds = 60;
    if (!l->rebind || l->rebind >= l->seconds)
        l->rebind = l->seconds - l->seconds / 8;
    if (!l->renew || l->renew >= l->rebind)
        l->renew = l->seconds / 2;
    if (!l->mask)
        memcpy(&l->mask, "\xff\xff\xff\x00", 4);
    return r->type;
}

enum dhcp_result dhcp_run(const struct net_io *io, const uint8_t mac[6], enum dhcp_mode mode,
                          struct net_lease *lease, uint64_t deadline)
{
    uint8_t frame[NET_FRAME_MAX];
    struct reply r;
    struct net_lease offer = *lease;
    uint32_t xid = net_random();
    uint64_t start = net_now_us(), next = start;
    uint64_t first = (mode == DHCP_ACQUIRE ? FIRST_RETRY_MS : RENEW_RETRY_MS) * 1000ull;
    uint64_t last = (mode == DHCP_ACQUIRE ? LAST_RETRY_MS : RENEW_LAST_RETRY_MS) * 1000ull;
    uint64_t interval = first;
    int type = mode == DHCP_ACQUIRE ? MSG_DISCOVER : MSG_REQUEST, tries = 0;

    for (;;) {
        uint64_t now = net_now_us();
        if (now >= deadline)
            return DHCP_TIMEOUT;
        if (now >= next) {
            if (type == MSG_REQUEST && mode == DHCP_ACQUIRE && tries++ == REQUEST_TRIES) {
                type = MSG_DISCOVER;
                xid = net_random();
            }
            uint64_t secs = (now - start) / 1000000;
            size_t len = build(frame, mac, xid, secs > 65535 ? 65535 : (unsigned)secs, type, mode, &offer);
            if (io->send(io->ctx, frame, len) < 0)
                return DHCP_IO_ERROR;
            next = now + interval;
            interval = interval * 2 > last ? last : interval * 2;
        }
        uint64_t until = next < deadline ? next : deadline;
        int n = io->recv(io->ctx, frame, sizeof frame, (int)((until - now + 999) / 1000));
        if (n < 0)
            return DHCP_IO_ERROR;
        int got = n ? parse(frame, (size_t)n, mac, xid, &r) : 0;

        if (got == MSG_OFFER && type == MSG_DISCOVER && r.lease.addr) {
            offer = r.lease;
            type = MSG_REQUEST;
            tries = 0;
            next = 0;
            interval = first;
        } else if (got == MSG_ACK && type == MSG_REQUEST && r.lease.addr) {
            *lease = r.lease;
            return DHCP_OK;
        } else if (got == MSG_NAK && type == MSG_REQUEST) {
            if (mode != DHCP_ACQUIRE)
                return DHCP_NAK;
            type = MSG_DISCOVER;
            xid = net_random();
        }
    }
}

const uint8_t *bpf_next_frame(const uint8_t *buf, size_t len, size_t *off, size_t *frame_len)
{
    /* struct bpf_hdr: an 8-byte time stamp, caplen, datalen, then the 16-bit header length. */
    uint32_t caplen;
    uint16_t hdrlen;
    if (*off > len || len - *off < 18)
        return NULL;
    memcpy(&caplen, buf + *off + 8, 4);
    memcpy(&hdrlen, buf + *off + 16, 2);
    if (hdrlen < 18 || hdrlen > len - *off || caplen > len - *off - hdrlen)
        return NULL;
    const uint8_t *frame = buf + *off + hdrlen;
    *frame_len = caplen;
    *off += ((size_t)hdrlen + caplen + 3) & ~(size_t)3;
    return frame;
}
