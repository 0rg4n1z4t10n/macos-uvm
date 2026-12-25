#include "net_dhcp.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <net/if.h>
#include <netinet/in.h>
#include <signal.h>
#include <spawn.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

/* When the network was ready, in seconds of kernel uptime. */
#define RUN_READY "/private/var/run/uvm-net.txt"
/* What the network gave us, for layers that tell configd: configd removes resolv.conf and the default route. */
#define RUN_LEASE "/private/var/run/uvm-lease.txt"
#define RUN_RESOLV "/private/var/run/resolv.conf"
#define ETC_RESOLV "/private/etc/resolv.conf"

struct options {
    const char *ifname;
    int timeout_ms;
    int is_static;
    struct net_lease fixed;
    uint32_t dns[NET_MAX_DNS];
    int ndns;
};

static void say(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void say(const char *fmt, ...)
{
    char line[512];
    va_list ap;
    int n = snprintf(line, sizeof line, "net: ");
    va_start(ap, fmt);
    vsnprintf(line + n, sizeof line - (size_t)n - 1, fmt, ap);
    va_end(ap);
    strcat(line, "\n");
    if (write(1, line, strlen(line)) < 0) {}
}

static const char *ip4(uint32_t addr, char buf[INET_ADDRSTRLEN])
{
    return inet_ntop(AF_INET, &addr, buf, INET_ADDRSTRLEN);
}

static int prefix_len(uint32_t mask)
{
    return __builtin_popcount(mask);
}

static void nap(int ms)
{
    struct timespec ts = { ms / 1000, (ms % 1000) * 1000000L };
    nanosleep(&ts, NULL);
}

static int write_file(const char *path, const char *text)
{
    char tmp[256];
    snprintf(tmp, sizeof tmp, "%s.uvm", path);
    int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (fd < 0)
        return -1;
    size_t len = strlen(text);
    int ok = write(fd, text, len) == (ssize_t)len;
    int err = errno;
    if (close(fd) || !ok || rename(tmp, path)) {
        err = ok ? errno : err;
        unlink(tmp);
        errno = err;
        return -1;
    }
    return 0;
}

/* /etc/resolv.conf is usually a symbolic link to the one in /var/run. */
static void write_resolv(const char *run, const char *etc, const struct net_lease *l)
{
    char text[1024], ip[INET_ADDRSTRLEN];
    size_t n = 0;
    text[0] = 0;
    for (int i = 0; i < l->ndns; i++)
        n += (size_t)snprintf(text + n, sizeof text - n, "nameserver %s\n", ip4(l->dns[i], ip));
    if (l->search[0])
        snprintf(text + n, sizeof text - n, "search %s\n", l->search);

    struct stat a, b;
    if (write_file(run, text))
        say("%s: %s", run, strerror(errno));
    if (stat(run, &a) == 0 && stat(etc, &b) == 0 && a.st_dev == b.st_dev && a.st_ino == b.st_ino)
        return;
    if (write_file(etc, text))
        say("%s: %s", etc, strerror(errno));
}

static void write_lease(const char *path, const char *name, const struct net_lease *l)
{
    char text[1024], ip[INET_ADDRSTRLEN], mask[INET_ADDRSTRLEN];
    size_t n = (size_t)snprintf(text, sizeof text, "interface %s\naddress %s\nmask %s\n", name, ip4(l->addr, ip), ip4(l->mask, mask));
    if (l->router)
        n += (size_t)snprintf(text + n, sizeof text - n, "router %s\n", ip4(l->router, ip));
    for (int i = 0; i < l->ndns; i++)
        n += (size_t)snprintf(text + n, sizeof text - n, "dns %s\n", ip4(l->dns[i], ip));
    if (l->search[0])
        snprintf(text + n, sizeof text - n, "search %s\n", l->search);
    if (write_file(path, text))
        say("%s: %s", path, strerror(errno));
}

static int parse_ip4(const char *s, uint32_t *out)
{
    return inet_pton(AF_INET, s, out) == 1 ? 0 : -1;
}

/* ADDR/PREFIX,GW[,DNS...] */
static int parse_static(const char *arg, struct net_lease *l)
{
    char buf[256], *save = NULL;
    if (strlen(arg) >= sizeof buf)
        return -1;
    strcpy(buf, arg);
    char *addr = strtok_r(buf, ",", &save), *gw = strtok_r(NULL, ",", &save), *slash, *end;
    if (!addr || !gw || !(slash = strchr(addr, '/')))
        return -1;
    *slash++ = 0;
    long prefix = strtol(slash, &end, 10);
    if (end == slash || *end || prefix < 1 || prefix > 32 || parse_ip4(addr, &l->addr) || parse_ip4(gw, &l->router))
        return -1;
    l->mask = htonl(0xffffffffu << (32 - prefix));
    for (char *d; (d = strtok_r(NULL, ",", &save));)
        if (l->ndns == NET_MAX_DNS || parse_ip4(d, &l->dns[l->ndns++]))
            return -1;
    return 0;
}

static int parse_options(int argc, char **argv, struct options *o)
{
    memset(o, 0, sizeof *o);
    o->timeout_ms = 30000;
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i], *v = i + 1 < argc ? argv[i + 1] : NULL;
        if (a[0] != '-' && !o->ifname && a[0] && strlen(a) < IFNAMSIZ) {
            o->ifname = a;
            continue;
        }
        if (!v)
            return -1;
        i++;
        if (!strcmp(a, "--timeout")) {
            char *end;
            long ms = strtol(v, &end, 10);
            if (end == v || *end || ms < 1 || ms > 86400000)
                return -1;
            o->timeout_ms = (int)ms;
        } else if (!strcmp(a, "--static")) {
            if (o->is_static || parse_static(v, &o->fixed))
                return -1;
            o->is_static = 1;
        } else if (!strcmp(a, "--dns")) {
            if (o->ndns == NET_MAX_DNS || parse_ip4(v, &o->dns[o->ndns++]))
                return -1;
        } else {
            return -1;
        }
    }
    return o->ifname ? 0 : -1;
}

static void use_given_dns(const struct options *o, struct net_lease *l)
{
    if (o->ndns) {
        memcpy(l->dns, o->dns, sizeof l->dns);
        l->ndns = o->ndns;
    }
}

#ifdef __APPLE__
#include "net_iokit.h"

#include <ifaddrs.h>
#include <net/bpf.h>
#include <net/if_dl.h>
#include <net/route.h>
#include <sys/select.h>

/* netinet/in_var.h and netinet6/in6_var.h */
struct in4_alias {
    char name[IFNAMSIZ];
    struct sockaddr_in addr, broadaddr, mask;
};
struct in6_alias {
    char name[IFNAMSIZ];
    struct sockaddr_in6 addr, dstaddr, prefixmask;
    int flags;
    struct {
        time_t expire, preferred;
        uint32_t vltime, pltime;
    } lifetime;
};
#define ADD_IN4 _IOW('i', 26, struct ifaliasreq)
#define DEL_IN4 _IOW('i', 25, struct ifreq)
#define ADD_IN6 _IOW('i', 26, struct in6_alias)
_Static_assert(sizeof(struct filter_insn) == sizeof(struct bpf_insn), "bpf_insn");
_Static_assert(sizeof(struct in4_alias) == sizeof(struct ifaliasreq), "in_aliasreq");
_Static_assert(sizeof(struct in6_alias) == 128, "in6_aliasreq");

struct bpf {
    int fd;
    uint8_t *buf;
    unsigned cap;
    size_t len, off;
};

static struct sockaddr_in sin4(uint32_t addr)
{
    struct sockaddr_in s = { .sin_len = sizeof s, .sin_family = AF_INET, .sin_addr.s_addr = addr };
    return s;
}

static int if_up(int s, const char *name)
{
    struct ifreq r = { 0 };
    strlcpy(r.ifr_name, name, sizeof r.ifr_name);
    if (ioctl(s, SIOCGIFFLAGS, &r) < 0)
        return -1;
    if (r.ifr_flags & IFF_UP)
        return 0;
    r.ifr_flags |= IFF_UP;
    return ioctl(s, SIOCSIFFLAGS, &r);
}

static int add_addr(int s, const char *name, uint32_t addr, uint32_t mask)
{
    struct in4_alias a = { .addr = sin4(addr), .mask = sin4(mask) };
    strlcpy(a.name, name, sizeof a.name);
    if (strcmp(name, "lo0"))
        a.broadaddr = sin4(addr | ~mask);
    return ioctl(s, ADD_IN4, &a);
}

static void del_addr(int s, const char *name, uint32_t addr)
{
    struct ifreq r = { 0 };
    struct sockaddr_in sin = sin4(addr);
    strlcpy(r.ifr_name, name, sizeof r.ifr_name);
    memcpy(&r.ifr_addr, &sin, sizeof sin);
    ioctl(s, DEL_IN4, &r);
}

static void loopback_up(int s)
{
    if (if_up(s, "lo0") || add_addr(s, "lo0", htonl(INADDR_LOOPBACK), htonl(0xff000000)))
        say("lo0: %s", strerror(errno));

    struct in6_alias a = { 0 };
    strlcpy(a.name, "lo0", sizeof a.name);
    a.addr.sin6_len = a.prefixmask.sin6_len = sizeof a.addr;
    a.addr.sin6_family = a.prefixmask.sin6_family = AF_INET6;
    a.addr.sin6_addr = in6addr_loopback;
    memset(&a.prefixmask.sin6_addr, 0xff, 16);
    a.lifetime.vltime = a.lifetime.pltime = 0xffffffff;
    int s6 = socket(AF_INET6, SOCK_DGRAM, 0);
    if (s6 < 0 || ioctl(s6, ADD_IN6, &a) < 0)
        say("lo0 inet6: %s", strerror(errno));
    if (s6 >= 0)
        close(s6);
}

static int route_msg(int type, uint32_t router)
{
    struct {
        struct rt_msghdr h;
        struct sockaddr_in dst, gw, mask;
    } m = { .dst = sin4(0), .gw = sin4(router), .mask = sin4(0) };
    m.h.rtm_msglen = sizeof m;
    m.h.rtm_version = RTM_VERSION;
    m.h.rtm_type = (u_char)type;
    m.h.rtm_flags = RTF_UP | RTF_GATEWAY | RTF_STATIC;
    m.h.rtm_addrs = RTA_DST | RTA_GATEWAY | RTA_NETMASK;
    m.h.rtm_seq = 1;
    int s = socket(PF_ROUTE, SOCK_RAW, AF_INET), r = -1;
    if (s >= 0) {
        shutdown(s, SHUT_RD);
        r = write(s, &m, sizeof m) == sizeof m ? 0 : -1;
        int err = errno;
        close(s);
        errno = err;
    }
    return r;
}

static int set_default_route(uint32_t router)
{
    int r = route_msg(RTM_ADD, router);
    if (r && errno == EEXIST) {
        route_msg(RTM_DELETE, router);
        r = route_msg(RTM_ADD, router);
    }
    return r;
}

static int apply(int s, const char *name, const struct net_lease *old, const struct net_lease *l)
{
    if (old && old->addr && old->addr != l->addr)
        del_addr(s, name, old->addr);
    if ((!old || old->addr != l->addr || old->mask != l->mask) && add_addr(s, name, l->addr, l->mask)) {
        say("%s: setting the address: %s", name, strerror(errno));
        return -1;
    }
    if (l->router && (!old || old->addr != l->addr || old->router != l->router) && set_default_route(l->router))
        say("default route: %s", strerror(errno));
    if (l->ndns && (!old || old->ndns != l->ndns || memcmp(old->dns, l->dns, sizeof l->dns) || strcmp(old->search, l->search)))
        write_resolv(RUN_RESOLV, ETC_RESOLV, l);
    write_lease(RUN_LEASE, name, l);
    return 0;
}

/* For a driver that wants Apple's entitlement, see README.md. */
static int name_as_configd(void)
{
    char *argv[] = { "/usr/libexec/configd", NULL };
    char *env[] = { "DYLD_INSERT_LIBRARIES=/usr/local/uvm/uvm-ifname.dylib", NULL };
    pid_t pid;
    int st = posix_spawn(&pid, argv[0], NULL, NULL, argv, env);
    if (st) {
        say("%s: %s", argv[0], strerror(st));
        return -1;
    }
    while (waitpid(pid, &st, 0) < 0)
        if (errno != EINTR)
            return -1;
    if (st)
        say("naming interfaces through configd: status 0x%x", st);
    return st ? -1 : 0;
}

static int wait_interface(const char *name, uint64_t deadline)
{
    int step = 1, told = 0;
    while (!if_nametoindex(name)) {
        int r = net_name_interfaces();
        if (if_nametoindex(name))
            break;
        if (r == NET_IOKIT_NOT_PRIVILEGED) {
            if (!told && name_as_configd() == 0) {
                nap(1);
                continue;
            }
            told = 1;
        } else if (r && r != NET_IOKIT_NOT_FOUND && !told) {
            say("naming interfaces: 0x%x", (unsigned)r);
            told = 1;
        }
        if (net_now_us() >= deadline)
            return -1;
        nap(step);
        step = step * 2 > 20 ? 20 : step * 2;
    }
    return 0;
}

static int get_mac(const char *name, uint8_t mac[6])
{
    struct ifaddrs *list;
    int found = -1;
    if (getifaddrs(&list))
        return -1;
    for (struct ifaddrs *i = list; i; i = i->ifa_next) {
        const struct sockaddr_dl *dl = (const void *)i->ifa_addr;
        if (dl && dl->sdl_family == AF_LINK && dl->sdl_alen == 6 && !strcmp(i->ifa_name, name)) {
            memcpy(mac, LLADDR(dl), 6);
            found = 0;
        }
    }
    freeifaddrs(list);
    return found;
}

static void bpf_shut(struct bpf *b)
{
    if (b->fd >= 0)
        close(b->fd);
    free(b->buf);
    b->fd = -1;
    b->buf = NULL;
}

static int bpf_start(struct bpf *b, const char *ifname)
{
    struct bpf_program prog = { DHCP_FILTER_LEN, (struct bpf_insn *)(uintptr_t)dhcp_filter };
    struct ifreq r = { 0 };
    unsigned on = 1, off = 0, dlt = 0;
    char path[32];

    memset(b, 0, sizeof *b);
    b->fd = -1;
    for (int i = 0; i < 256 && b->fd < 0; i++) {
        snprintf(path, sizeof path, "/dev/bpf%d", i);
        b->fd = open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC);
        if (b->fd < 0 && errno != EBUSY)
            break;
    }
    if (b->fd < 0) {
        say("%s: %s", path, strerror(errno));
        return -1;
    }
    strlcpy(r.ifr_name, ifname, sizeof r.ifr_name);
    if (ioctl(b->fd, BIOCSETIF, &r) || ioctl(b->fd, BIOCIMMEDIATE, &on) ||
        ioctl(b->fd, BIOCSHDRCMPLT, &on) || ioctl(b->fd, BIOCSSEESENT, &off) ||
        ioctl(b->fd, BIOCSETF, &prog) || ioctl(b->fd, BIOCGBLEN, &b->cap) ||
        ioctl(b->fd, BIOCGDLT, &dlt) || dlt != DLT_EN10MB || !(b->buf = malloc(b->cap))) {
        say("bpf on %s: %s", ifname, dlt && dlt != DLT_EN10MB ? "not Ethernet" : strerror(errno));
        bpf_shut(b);
        return -1;
    }
    return 0;
}

static int bpf_send(void *ctx, const uint8_t *frame, size_t len)
{
    struct bpf *b = ctx;
    if (write(b->fd, frame, len) == (ssize_t)len || errno != ENXIO)
        return 0;
    return -1;
}

static int bpf_recv(void *ctx, uint8_t *frame, size_t cap, int timeout_ms)
{
    struct bpf *b = ctx;
    for (;;) {
        size_t n;
        const uint8_t *f = b->len ? bpf_next_frame(b->buf, b->len, &b->off, &n) : NULL;
        if (f && n <= cap) {
            memcpy(frame, f, n);
            return (int)n;
        }
        if (f)
            continue;
        b->len = b->off = 0;
        fd_set set;
        struct timeval tv = { timeout_ms / 1000, (timeout_ms % 1000) * 1000 };
        FD_ZERO(&set);
        FD_SET(b->fd, &set);
        int r = select(b->fd + 1, &set, NULL, NULL, &tv);
        if (r <= 0)
            return r < 0 && errno != EINTR ? -1 : 0;
        ssize_t got = read(b->fd, b->buf, b->cap);
        if (got < 0 && errno != EINTR && errno != EAGAIN)
            return -1;
        if (got <= 0)
            return 0;
        b->len = (size_t)got;
    }
}

static enum dhcp_result dhcp_on(const char *ifname, const uint8_t mac[6], enum dhcp_mode mode,
                                struct net_lease *l, uint64_t deadline)
{
    struct bpf b;
    if (bpf_start(&b, ifname))
        return DHCP_IO_ERROR;
    struct net_io io = { &b, bpf_send, bpf_recv };
    enum dhcp_result r = dhcp_run(&io, mac, mode, l, deadline);
    bpf_shut(&b);
    return r;
}

static void sleep_until(uint64_t when)
{
    for (uint64_t now; (now = net_now_us()) < when;) {
        uint64_t ms = (when - now) / 1000 + 1;
        nap(ms > 60000 ? 60000 : (int)ms);
    }
}

/* Keeps the lease until it is lost, then returns. */
static void hold_lease(int s, const struct options *o, const uint8_t mac[6], struct net_lease *l, uint64_t got)
{
    while (l->seconds != 0xffffffff) {
        uint64_t rebind = got + l->rebind * 1000000ull, end = got + l->seconds * 1000000ull;
        struct net_lease new = *l;
        sleep_until(got + l->renew * 1000000ull);

        enum dhcp_result r = DHCP_TIMEOUT;
        while (r != DHCP_OK && r != DHCP_NAK && net_now_us() < end) {
            enum dhcp_mode mode = net_now_us() < rebind ? DHCP_RENEW : DHCP_REBIND;
            uint64_t asked = net_now_us();
            r = dhcp_on(o->ifname, mac, mode, &new, mode == DHCP_RENEW ? rebind : end);
            if (r == DHCP_OK)
                got = asked;
            if (r == DHCP_IO_ERROR)
                nap(1000);
        }
        if (r != DHCP_OK) {
            say("%s: lease lost", o->ifname);
            del_addr(s, o->ifname, l->addr);
            return;
        }
        use_given_dns(o, &new);
        if (new.addr != l->addr)
            say("%s: address changed on renewal", o->ifname);
        apply(s, o->ifname, l, &new);
        *l = new;
    }
    for (;;)
        pause();
}

static int run(const struct options *o)
{
    uint64_t start = net_now_us(), deadline = start + (uint64_t)o->timeout_ms * 1000;
    int s = socket(AF_INET, SOCK_DGRAM, 0);
    if (s < 0) {
        say("socket: %s", strerror(errno));
        return 1;
    }
    fcntl(s, F_SETFD, FD_CLOEXEC);
    loopback_up(s);

    for (int first = 1;; first = 0) {
        uint64_t t0 = net_now_us();
        if (wait_interface(o->ifname, deadline)) {
            say("%s didn't appear in %d ms", o->ifname, o->timeout_ms);
            return 1;
        }
        uint64_t t1 = net_now_us();
        if (if_up(s, o->ifname))
            say("%s up: %s", o->ifname, strerror(errno));
        uint64_t t2 = net_now_us();

        uint8_t mac[6];
        struct net_lease l = o->fixed;
        if (!o->is_static) {
            enum dhcp_result r = get_mac(o->ifname, mac) ? DHCP_IO_ERROR
                                                         : dhcp_on(o->ifname, mac, DHCP_ACQUIRE, &l, deadline);
            if (r != DHCP_OK) {
                if (net_now_us() >= deadline) {
                    say("%s: no DHCP lease in %d ms", o->ifname, o->timeout_ms);
                    return 1;
                }
                nap(20);
                continue;
            }
        }
        uint64_t t3 = net_now_us();
        use_given_dns(o, &l);
        if (apply(s, o->ifname, NULL, &l))
            return 1;
        uint64_t t4 = net_now_us();

        char a[INET_ADDRSTRLEN], g[INET_ADDRSTRLEN], d[INET_ADDRSTRLEN];
        say("%s %s/%d gateway %s dns %s lease %u s; ms: interface %.1f, up %.1f, dhcp %.1f, setup %.1f, all %.1f",
            o->ifname, ip4(l.addr, a), prefix_len(l.mask), ip4(l.router, g), l.ndns ? ip4(l.dns[0], d) : "none",
            o->is_static ? 0 : l.seconds, (double)(t1 - t0) / 1e3, (double)(t2 - t1) / 1e3,
            (double)(t3 - t2) / 1e3, (double)(t4 - t3) / 1e3, (double)(t4 - (first ? start : t0)) / 1e3);
#ifdef __APPLE__
        snprintf(a, sizeof a, "%.3f\n", (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9);
        write_file(RUN_READY, a);
#endif
        if (o->is_static)
            return 0;
        hold_lease(s, o, mac, &l, t2);
        deadline = UINT64_MAX;
    }
}
#else
static int run(const struct options *o)
{
    say("%s: only macOS is supported", o->ifname);
    (void)write_resolv;
    (void)write_lease;
    (void)prefix_len;
    (void)use_given_dns;
    (void)nap;
    return 1;
}
#endif

int net_main(int argc, char **argv)
{
    struct options o;
    if (parse_options(argc, argv, &o)) {
        fprintf(stderr, "usage: net IFNAME [--timeout MS] [--static ADDR/PREFIX,GATEWAY[,DNS...]] [--dns ADDR]...\n");
        return 64;
    }
    signal(SIGPIPE, SIG_IGN);
    return run(&o);
}
