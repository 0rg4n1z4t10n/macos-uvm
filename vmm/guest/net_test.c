/* Test harness for net.c and net_dhcp.c, driven by test_net.py. */
#include "net.c"

#include <poll.h>
#ifdef __linux__
#include <linux/filter.h>
#endif

static int fd_send(void *ctx, const uint8_t *frame, size_t len)
{
    return send(*(int *)ctx, frame, len, 0) < 0 ? -1 : 0;
}

static int fd_recv(void *ctx, uint8_t *frame, size_t cap, int timeout_ms)
{
    struct pollfd p = { *(int *)ctx, POLLIN, 0 };
    if (poll(&p, 1, timeout_ms) <= 0)
        return 0;
    ssize_t n = recv(p.fd, frame, cap, 0);
    return n <= 0 ? -1 : (int)n;
}

static void print_lease(const struct net_lease *l)
{
    char b[INET_ADDRSTRLEN];
    printf(" addr=%s/%d", ip4(l->addr, b), prefix_len(l->mask));
    printf(" router=%s", ip4(l->router, b));
    printf(" server=%s", ip4(l->server, b));
    for (int i = 0; i < l->ndns; i++)
        printf(" dns=%s", ip4(l->dns[i], b));
    printf(" lease=%u,%u,%u search=[%s]\n", l->seconds, l->renew, l->rebind, l->search);
}

static uint64_t rng = 88172645463325252ull;
static uint32_t rnd(uint32_t n)
{
    rng ^= rng << 13, rng ^= rng >> 7, rng ^= rng << 17;
    return (uint32_t)(rng >> 20) % n;
}

struct fuzz {
    uint8_t sent[NET_FRAME_MAX];
    size_t len;
    int left;
};

static int fuzz_send(void *ctx, const uint8_t *frame, size_t len)
{
    struct fuzz *f = ctx;
    memcpy(f->sent, frame, len);
    f->len = len;
    return 0;
}

/* Turns the client's own request into a reply with random options, then damages some of it. */
static int fuzz_recv(void *ctx, uint8_t *frame, size_t cap, int timeout_ms)
{
    struct fuzz *f = ctx;
    (void)timeout_ms;
    if (f->left-- <= 0)
        return -1;
    size_t len = 282 + rnd(700);
    if (len > cap)
        len = cap;
    memset(frame, 0, len);
    memcpy(frame, f->sent, 282 < f->len ? 282 : f->len);
    memcpy(frame, f->sent + 6, 6);
    frame[16] = (uint8_t)((len - 14) >> 8), frame[17] = (uint8_t)(len - 14);
    frame[35] = 67, frame[37] = 68, frame[42] = 2;
    frame[58] = 10;
    size_t p = 282;
    if (p + 3 < len)
        frame[p++] = 53, frame[p++] = 1, frame[p++] = (uint8_t)(rnd(3) ? 2 + 3 * rnd(2) : rnd(9));
    static const uint8_t codes[] = { 1, 3, 6, 15, 51, 54, 58, 59, 119, 119, 0, 255 };
    while (p + 2 < len && rnd(20)) {
        frame[p++] = codes[rnd(sizeof codes)];
        size_t n = rnd(3) ? 4 : rnd(256);
        frame[p++] = (uint8_t)n;
        for (size_t i = 0; i < n && p < len; i++)
            frame[p++] = (uint8_t)(rnd(4) ? rnd(8) : rnd(256));
    }
    for (uint32_t i = rnd(4) ? 0 : rnd(8); i; i--)
        frame[rnd((uint32_t)len)] = (uint8_t)rnd(256);
    return (int)(rnd(8) ? len : rnd((uint32_t)len + 1));
}

static int fuzz(int rounds)
{
    static const uint8_t mac[6] = { 2, 1, 2, 3, 4, 5 };
    int ok = 0;
    for (int i = 0; i < rounds; i++) {
        struct fuzz f = { .left = 40 };
        struct net_io io = { &f, fuzz_send, fuzz_recv };
        struct net_lease l = { 0 };
        enum dhcp_mode mode = (enum dhcp_mode)rnd(3);
        ok += dhcp_run(&io, mac, mode, &l, net_now_us() + 1000000) == DHCP_OK;
        if (strlen(l.search) >= sizeof l.search)
            abort();

        size_t len = rnd(300), off = 0, n;
        uint8_t *buf = malloc(len ? len : 1);
        for (size_t j = 0; j < len; j++)
            buf[j] = (uint8_t)(rnd(3) ? 0 : rnd(64));
        const uint8_t *frame;
        volatile uint8_t sink = 0;
        while ((frame = bpf_next_frame(buf, len, &off, &n)))
            for (size_t j = 0; j < n; j++)
                sink ^= frame[j];
        free(buf);
    }
    printf("fuzz: %d rounds, %d leases\n", rounds, ok);
    return 0;
}

static size_t from_hex(const char *s, uint8_t *out, size_t cap)
{
    size_t n = 0;
    for (unsigned v; n < cap && sscanf(s, "%2x", &v) == 1; s += 2)
        out[n++] = (uint8_t)v;
    return n;
}

int main(int argc, char **argv)
{
    uint8_t buf[8192];
    const char *cmd = argc > 1 ? argv[1] : "";

    if (!strcmp(cmd, "dhcp") && argc >= 6) {
        int fd = atoi(argv[2]);
        struct net_io io = { &fd, fd_send, fd_recv };
        struct net_lease l = { 0 };
        from_hex(argv[3], buf, 6);
        enum dhcp_mode mode = (enum dhcp_mode)atoi(argv[4]);
        if (mode != DHCP_ACQUIRE) {
            parse_ip4(argv[6], &l.addr);
            parse_ip4(argv[7], &l.server);
            from_hex(argv[8], l.server_mac, 6);
        }
        uint64_t t = net_now_us();
        int r = dhcp_run(&io, buf, mode, &l, t + (uint64_t)atoi(argv[5]) * 1000);
        printf("result=%d ms=%.1f", r, (double)(net_now_us() - t) / 1e3);
        print_lease(&l);
        return 0;
    }
    if (!strcmp(cmd, "fuzz") && argc == 3)
        return fuzz(atoi(argv[2]));
    if (!strcmp(cmd, "bpf") && argc == 3) {
        size_t len = from_hex(argv[2], buf, sizeof buf), off = 0, n;
        for (const uint8_t *f; (f = bpf_next_frame(buf, len, &off, &n)); putchar('\n'))
            for (size_t i = 0; i < n; i++)
                printf("%02x", f[i]);
        return 0;
    }
#ifdef __linux__
    if (!strcmp(cmd, "filter") && argc == 3) {
        int sp[2];
        struct sock_fprog prog = { DHCP_FILTER_LEN, (struct sock_filter *)(uintptr_t)dhcp_filter };
        if (socketpair(AF_UNIX, SOCK_DGRAM, 0, sp) ||
            setsockopt(sp[1], SOL_SOCKET, SO_ATTACH_FILTER, &prog, sizeof prog))
            return 1;
        send(sp[0], buf, from_hex(argv[2], buf, sizeof buf), 0);
        printf("%s\n", recv(sp[1], buf, sizeof buf, MSG_DONTWAIT) > 0 ? "pass" : "drop");
        return 0;
    }
#endif
    if (!strcmp(cmd, "resolv") && argc == 6) {
        struct net_lease l = { 0 };
        parse_ip4(argv[4], &l.dns[l.ndns++]);
        snprintf(l.search, sizeof l.search, "%s", argv[5]);
        write_resolv(argv[2], argv[3], &l);
        return 0;
    }
    if (!strcmp(cmd, "lease") && argc == 4) {
        struct net_lease l = { 0 };
        if (parse_static(argv[3], &l))
            return 1;
        write_lease(argv[2], "en7", &l);
        return 0;
    }
    if (!strcmp(cmd, "options")) {
        struct options o;
        if (parse_options(argc - 1, argv + 1, &o)) {
            printf("bad\n");
            return 0;
        }
        use_given_dns(&o, &o.fixed);
        printf("if=%s timeout=%d static=%d", o.ifname, o.timeout_ms, o.is_static);
        print_lease(&o.fixed);
        return 0;
    }
    return 64;
}
