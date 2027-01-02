/*
 * Answers name lookups in place of mDNSResponder. On macOS getaddrinfo and its relatives (Libinfo's
 * mdns module) and the dns_sd.h calls talk to /var/run/mDNSResponder; this speaks that protocol
 * and asks ordinary DNS servers.
 */
#include "dns_msg.h"
#include "uvm.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <net/if.h>
#include <netdb.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <sys/sysctl.h>
#else
#include <sys/random.h>
#endif

#ifndef MSG_NOSIGNAL
#define MSG_NOSIGNAL 0
#endif

enum {
    HEADER = 28, MAX_BODY = 70000, MAX_OUT = 4 << 20, MAX_FDS = 8, MAX_SERVERS = 8, MAX_SEARCH = 6,
    MAX_QUERIES = 4096, MAX_FOLLOW = 8, CACHE_SLOTS = 1024, MAX_CACHED = 16384,
    LOOKUP_MS = 10000, TCP_MS = 3000, NO_SERVER_MS = 5, SEND_FAILED_MS = 50,
    MAX_TTL = 86400, MAX_NEGATIVE_TTL = 300, HOSTS_TTL = 60,
    DAEMON_VERSION = 26014003,
};

/* mDNSShared/dnssd_ipc.h and dns_sd.h */
enum {
    REQ_CONNECTION = 1, REQ_QUERY = 8, REQ_GETPROPERTY = 13, REQ_ADDRINFO = 15, REQ_DELEGATE = 19, REQ_CANCEL = 63,
    REPLY_QUERY = 68, REPLY_ADDRINFO = 72, REPLY_ERROR = 73,
    IPC_NO_REPLY = 1, IPC_NO_ERROR_SOCKET = 4,
    FLAG_MORE = 1, FLAG_ADD = 2, FLAG_INTERMEDIATES = 0x1000, FLAG_SUPPRESS_UNUSABLE = 0x8000, FLAG_TIMEOUT = 0x10000,
    PROTO_IPV4 = 1, PROTO_IPV6 = 2,
    ERR_UNKNOWN = -65537, ERR_NO_MEMORY = -65539, ERR_BAD_PARAM = -65540, ERR_UNSUPPORTED = -65544,
    ERR_NO_SUCH_RECORD = -65554, ERR_TIMEOUT = -65568,
};
#define IFINDEX_LOCAL_ONLY 0xffffffffu

struct client {
    struct client *next;
    int fd, shared, busy, dead;
    int fds[MAX_FDS], nfds;
    uint8_t *in, *out;
    size_t in_len, in_cap, out_len, out_pos, out_cap;
};

struct op {
    struct op *next;
    struct client *client;
    uint8_t context[8], reply;
    uint32_t flags;
    int type, class, search;
    uint8_t name[DNS_NAME_MAX];
};

struct query {
    struct query *next;
    struct op *ops;
    int type, class, done;
    uint8_t asked[DNS_NAME_MAX], name[DNS_NAME_MAX];
    struct dns_records records;
    uint16_t id;
    int follows, attempt, rounds;
    unsigned failed;
    uint64_t next_at, deadline;
    int udp, udp_family;
    int tcp, tcp_server, tcp_failed;
    uint8_t *tcp_buf;
    size_t tcp_len, tcp_pos;
    int tcp_reading;
};

struct result {
    int type, class, error;
    uint64_t stored, expires;
    uint8_t asked[DNS_NAME_MAX], name[DNS_NAME_MAX];
    uint32_t ttl;
    size_t len;
    uint8_t *data;
};

struct server {
    struct sockaddr_storage addr;
    socklen_t len;
};

struct watched_file {
    const char *path;
    struct stat st;
    int seen;
    char *text;
};

static struct client *clients;
static struct query *queries;
static int nqueries;
static struct result *cache[CACHE_SLOTS];
static struct server servers[MAX_SERVERS];
static int nservers, preferred, fixed_servers, verbose;
static uint8_t searches[MAX_SEARCH][DNS_NAME_MAX];
static int nsearches;
static struct watched_file resolv = { .path = "/etc/resolv.conf" }, hosts = { .path = "/etc/hosts" };

static void say(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void say(const char *fmt, ...)
{
    char line[2 * DNS_TEXT_MAX];
    va_list ap;
    int n = snprintf(line, sizeof line, "dns: ");
    va_start(ap, fmt);
    vsnprintf(line + n, sizeof line - (size_t)n - 1, fmt, ap);
    va_end(ap);
    strcat(line, "\n");
    if (write(2, line, strlen(line)) < 0) {}
}

static uint64_t now_ms(void)
{
#if UVM_OLD
    return uptime_ns() / 1000000;
#else
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000 + (uint64_t)ts.tv_nsec / 1000000;
#endif
}

static uint16_t random16(void)
{
    uint16_t v = 0;
#ifdef __APPLE__
    arc4random_buf(&v, sizeof v);
#else
    if (getrandom(&v, sizeof v, 0) < 0)
        v = (uint16_t)now_ms();
#endif
    return v;
}

static void prepare_fd(int fd)
{
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
#ifdef SO_NOSIGPIPE
    int on = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
#endif
}

static uint8_t *put32(uint8_t *p, uint32_t v)
{
    v = htonl(v);
    memcpy(p, &v, 4);
    return p + 4;
}

static uint8_t *put16(uint8_t *p, unsigned v)
{
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)v;
    return p + 2;
}

static uint32_t get32(const uint8_t *p)
{
    uint32_t v;
    memcpy(&v, p, 4);
    return ntohl(v);
}

static unsigned get16(const uint8_t *p) { return (unsigned)p[0] << 8 | p[1]; }

/* ---- configuration files ---- */

#ifdef __APPLE__
#define MTIME st_mtimespec
#else
#define MTIME st_mtim
#endif

/* Reads the file again if it changed; returns whether it did. */
static int refresh(struct watched_file *f)
{
    struct stat st;
    if (stat(f->path, &st)) {
        int changed = f->seen;
        f->seen = 0;
        free(f->text);
        f->text = NULL;
        return changed;
    }
    if (f->seen && st.st_ino == f->st.st_ino && st.st_size == f->st.st_size &&
        !memcmp(&st.MTIME, &f->st.MTIME, sizeof st.MTIME))
        return 0;
    int fd = open(f->path, O_RDONLY | O_CLOEXEC);
    char *text = fd >= 0 && st.st_size < 1 << 24 ? malloc((size_t)st.st_size + 1) : NULL;
    ssize_t n = text ? read(fd, text, (size_t)st.st_size) : -1;
    if (fd >= 0)
        close(fd);
    if (n < 0) {
        free(text);
        return 0;
    }
    for (ssize_t i = 0; i < n; i++)
        if (!text[i])
            text[i] = ' ';
    text[n] = 0;
    free(f->text);
    f->text = text;
    f->st = st;
    f->seen = 1;
    return 1;
}

/* Splits off the next line and removes its comment. */
static size_t next_line(const char **p, char *line, size_t cap, const char *comments)
{
    const char *s = *p, *e = strchr(s, '\n');
    size_t len = e ? (size_t)(e - s) : strlen(s), all = len + (e != NULL);
    if (len >= cap)
        len = cap - 1;
    memcpy(line, s, len);
    line[len] = 0;
    line[strcspn(line, comments)] = 0;
    *p = s + all;
    return all;
}

static int parse_server(const char *text, struct server *s)
{
    char buf[80], *port = NULL, *host = buf;
    long number = 53;
    if (strlen(text) >= sizeof buf)
        return -1;
    strcpy(buf, text);
    if (buf[0] == '[') {
        char *end = strchr(++host, ']');
        if (!end || (end[1] && end[1] != ':'))
            return -1;
        port = end[1] ? end + 2 : NULL;
        *end = 0;
    } else if ((port = strchr(buf, ':')) && !strchr(port + 1, ':')) {
        *port++ = 0;
    } else {
        port = NULL;
    }
    if (port) {
        char *end;
        number = strtol(port, &end, 10);
        if (end == port || *end || number < 1 || number > 65535)
            return -1;
    }
    memset(s, 0, sizeof *s);
    struct sockaddr_in *v4 = (void *)&s->addr;
    struct sockaddr_in6 *v6 = (void *)&s->addr;
    if (inet_pton(AF_INET, host, &v4->sin_addr) == 1) {
        v4->sin_family = AF_INET;
        v4->sin_port = htons((uint16_t)number);
        s->len = sizeof *v4;
    } else {
        char *scope = strchr(host, '%');
        if (scope)
            *scope++ = 0;
        if (inet_pton(AF_INET6, host, &v6->sin6_addr) != 1)
            return -1;
        v6->sin6_family = AF_INET6;
        v6->sin6_port = htons((uint16_t)number);
        v6->sin6_scope_id = scope ? if_nametoindex(scope) : 0;
        s->len = sizeof *v6;
    }
#ifdef __APPLE__
    s->addr.ss_len = (uint8_t)s->len;
#endif
    return 0;
}

static void refresh_servers(void)
{
    char line[1024], *save;
    if (!refresh(&resolv))
        return;
    if (!fixed_servers)
        nservers = preferred = 0;
    nsearches = 0;
    for (const char *p = resolv.text; p && *p;) {
        next_line(&p, line, sizeof line, "#;\r");
        char *key = strtok_r(line, " \t", &save), *v;
        if (!key)
            continue;
        if (!strcmp(key, "nameserver") && !fixed_servers && nservers < MAX_SERVERS) {
            v = strtok_r(NULL, " \t", &save);
            /* An IPv6 address in resolv.conf has no brackets, and the port can't be given. */
            if (v && !parse_server(v, &servers[nservers]))
                nservers++;
        } else if (!strcmp(key, "search") || !strcmp(key, "domain")) {
            nsearches = 0;
            while (nsearches < MAX_SEARCH && (v = strtok_r(NULL, " \t", &save)))
                if (dns_name_from_text(v, searches[nsearches]) > 1)
                    nsearches++;
        }
    }
}

/* ---- clients ---- */

static void client_dies(struct client *c)
{
    c->dead = 1;
}

static uint8_t *reserve(struct client *c, size_t len)
{
    if (c->dead)
        return NULL;
    if (c->out_pos == c->out_len)
        c->out_pos = c->out_len = 0;
    if (c->out_len + len > c->out_cap) {
        size_t cap = (c->out_len + len) * 2;
        uint8_t *p = c->out_len + len > MAX_OUT ? NULL : realloc(c->out, cap);
        if (!p) {
            client_dies(c);
            return NULL;
        }
        c->out = p;
        c->out_cap = cap;
    }
    c->out_len += len;
    return c->out + c->out_len - len;
}

static void flush(struct client *c)
{
    while (!c->dead && c->out_pos < c->out_len) {
        ssize_t n = send(c->fd, c->out + c->out_pos, c->out_len - c->out_pos, MSG_NOSIGNAL);
        if (n < 0 && errno == EINTR)
            continue;
        if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK || errno == ENOBUFS))
            return;
        if (n <= 0)
            client_dies(c);
        else
            c->out_pos += (size_t)n;
    }
}

static uint8_t *put_header(uint8_t *p, unsigned op, const uint8_t context[8], size_t body)
{
    p = put32(p, 1);
    p = put32(p, (uint32_t)body);
    p = put32(p, 0);
    p = put32(p, op);
    memcpy(p, context, 8);
    return put32(p + 8, 0);
}

static void send_record(const struct op *op, uint32_t flags, int error, const uint8_t *name, int type,
                        int class, const uint8_t *data, size_t len, uint32_t ttl)
{
    char text[DNS_TEXT_MAX];
    dns_name_to_text(name, text);
    size_t tlen = strlen(text) + 1, body = 12 + tlen + 6 + len + 4;
    uint8_t *p = reserve(op->client, HEADER + body);
    if (!p)
        return;
    p = put_header(p, op->reply, op->context, body);
    p = put32(p, flags);
    p = put32(p, 0);
    p = put32(p, (uint32_t)error);
    memcpy(p, text, tlen);
    p = put16(p + tlen, (unsigned)type);
    p = put16(p, (unsigned)class);
    p = put16(p, (unsigned)len);
    if (len)
        memcpy(p, data, len);
    put32(p + len, ttl);
}

/*
 * Libinfo takes a reply without FLAG_MORE as the end of everything it waits for, so only the last
 * record of an answer goes without it, and that one has the type that was asked for.
 */
static void deliver(const struct op *op, const struct result *r)
{
    int aliases = op->flags & FLAG_INTERMEDIATES || op->type == T_CNAME || op->type == T_ANY;
    int negative = r->error && (op->flags & (FLAG_INTERMEDIATES | FLAG_TIMEOUT) || r->error != ERR_NO_SUCH_RECORD);
    uint32_t age = (uint32_t)((now_ms() - r->stored) / 1000);
    struct dns_rr rr;
    size_t off = 0, wanted = 0;

    while (dns_records_next(r->data, r->len, &off, &rr))
        wanted += aliases || rr.type != T_CNAME;
    wanted += (size_t)negative;
    for (off = 0; dns_records_next(r->data, r->len, &off, &rr);)
        if (aliases || rr.type != T_CNAME)
            send_record(op, FLAG_ADD | (--wanted ? FLAG_MORE : 0), 0, rr.name, rr.type, rr.class, rr.data,
                        rr.data_len, rr.ttl > age ? rr.ttl - age : 0);
    if (negative)
        send_record(op, FLAG_ADD, r->error, r->name, op->type, op->class, NULL, 0, r->ttl);
    if (verbose) {
        char text[DNS_TEXT_MAX];
        dns_name_to_text(r->asked, text);
        say("%s type %d: %s", text, r->type, r->error ? "error" : "found");
    }
}

/* ---- answers without a server ---- */

static int is_localhost(const uint8_t *name)
{
    static const uint8_t localhost[] = "\x9localhost";
    size_t n = dns_name_len(name);
    if (n < sizeof localhost)
        return 0;
    const uint8_t *p = name;
    while (dns_name_len(p) > sizeof localhost)
        p += 1 + *p;
    return dns_name_eq(p, localhost);
}

/* 7.65.168.192.in-addr.arpa or the ip6.arpa form; returns the address family or 0. */
static int reverse_address(const uint8_t *name, uint8_t addr[16])
{
    static const uint8_t v4[] = "\x7in-addr\x4" "arpa", v6[] = "\x3ip6\x4" "arpa";
    const uint8_t *p = name;
    for (int i = 3; i >= 0; i--) {
        unsigned v = 0, n = *p;
        if (n < 1 || n > 3)
            break;
        for (unsigned j = 1; j <= n; j++)
            v = p[j] >= '0' && p[j] <= '9' ? v * 10 + (p[j] - '0') : 256;
        if (v > 255)
            break;
        addr[i] = (uint8_t)v;
        p += 1 + n;
        if (i == 0 && dns_name_eq(p, v4))
            return AF_INET;
    }
    p = name;
    memset(addr, 0, 16);
    for (int i = 31; i >= 0; i--, p += 2) {
        const char *hex = "0123456789abcdef", *d;
        if (*p != 1 || !p[1] || !(d = strchr(hex, p[1] | 0x20)))
            return 0;
        addr[i / 2] |= (uint8_t)((d - hex) << (i % 2 ? 0 : 4));
    }
    return dns_name_eq(p, v6) ? AF_INET6 : 0;
}

/* The address this machine uses towards the DNS server. */
static void own_address(uint8_t addr[4])
{
    static const uint8_t loopback[4] = { 127, 0, 0, 1 };
    struct sockaddr_in sin;
    socklen_t len = sizeof sin;
    memcpy(addr, loopback, 4);
    if (!nservers || servers[0].addr.ss_family != AF_INET)
        return;
    int s = socket(AF_INET, SOCK_DGRAM, 0);
    if (s < 0)
        return;
    if (!connect(s, (struct sockaddr *)&servers[0].addr, servers[0].len) &&
        !getsockname(s, (struct sockaddr *)&sin, &len))
        memcpy(addr, &sin.sin_addr, 4);
    close(s);
}

static int is_own_name(const uint8_t *name)
{
    char host[256];
    uint8_t own[DNS_NAME_MAX], with_local[DNS_NAME_MAX];
    if (gethostname(host, sizeof host) || !host[0])
        return 0;
    host[sizeof host - 1] = 0;
    if (dns_name_from_text(host, own) < 2)
        return 0;
    if (dns_name_eq(name, own))
        return 1;
    memcpy(with_local, own, sizeof own);
    return !dns_name_join(with_local, (const uint8_t *)"\x5local") && dns_name_eq(name, with_local);
}

/* Returns whether the name is known here, even if it has no record of that type. */
static int answer_locally(const uint8_t *name, int type, int class, struct dns_records *out)
{
    static const uint8_t ip4_loop[4] = { 127, 0, 0, 1 }, ip6_loop[16] = { [15] = 1 };
    uint8_t target[16], addr[16], word[DNS_NAME_MAX];
    char line[1024], *save, *tok;
    int known = 0, reverse = type == T_PTR ? reverse_address(name, target) : 0;

    if (class != C_IN || (type != T_A && type != T_AAAA && !reverse))
        return 0;
    refresh(&hosts);
    for (const char *p = hosts.text; p && *p;) {
        next_line(&p, line, sizeof line, "#\r");
        if (!(tok = strtok_r(line, " \t", &save)))
            continue;
        int family = inet_pton(AF_INET, tok, addr) == 1 ? AF_INET : inet_pton(AF_INET6, tok, addr) == 1 ? AF_INET6 : 0;
        size_t len = family == AF_INET ? 4 : 16;
        if (!family || (reverse && (family != reverse || memcmp(addr, target, len))))
            continue;
        while ((tok = strtok_r(NULL, " \t", &save))) {
            int n = dns_name_from_text(tok, word);
            if (n < 2)
                continue;
            if (reverse) {
                dns_records_add(out, name, T_PTR, C_IN, HOSTS_TTL, word, (size_t)n);
                return 1;
            }
            if (dns_name_eq(word, name)) {
                known = 1;
                if ((family == AF_INET) == (type == T_A))
                    dns_records_add(out, name, type, C_IN, HOSTS_TTL, addr, len);
                break;
            }
        }
    }
    if (known)
        return 1;
    if (reverse) {
        if (memcmp(target, reverse == AF_INET ? ip4_loop : ip6_loop, reverse == AF_INET ? 4 : 16))
            return 0;
        dns_records_add(out, name, T_PTR, C_IN, HOSTS_TTL, (const uint8_t *)"\x9localhost", 11);
        return 1;
    }
    if (is_localhost(name)) {
        dns_records_add(out, name, type, C_IN, HOSTS_TTL, type == T_A ? ip4_loop : ip6_loop, type == T_A ? 4 : 16);
        return 1;
    }
    if (is_own_name(name)) {
        own_address(addr);
        if (type == T_A)
            dns_records_add(out, name, T_A, C_IN, HOSTS_TTL, addr, 4);
        return 1;
    }
    return 0;
}

static int ipv6_usable(void)
{
    struct sockaddr_in6 sin6 = { .sin6_family = AF_INET6, .sin6_port = htons(53) };
    int s = socket(AF_INET6, SOCK_DGRAM, 0);
    if (s < 0)
        return 0;
#ifdef __APPLE__
    sin6.sin6_len = sizeof sin6;
#endif
    inet_pton(AF_INET6, "2001:4860:4860::8888", &sin6.sin6_addr);
    int ok = connect(s, (struct sockaddr *)&sin6, sizeof sin6) == 0;
    close(s);
    return ok;
}

/* ---- cache ---- */

static struct result **cache_slot(const uint8_t *name, int type, int class)
{
    uint32_t h = 2166136261u ^ (uint32_t)type ^ (uint32_t)class << 16;
    for (size_t i = 0, n = dns_name_len(name); i < n; i++)
        h = (h ^ (name[i] >= 'A' && name[i] <= 'Z' ? name[i] + 32u : name[i])) * 16777619u;
    return &cache[(h ^ h >> 15) % CACHE_SLOTS];
}

static const struct result *cache_find(const uint8_t *name, int type, int class)
{
    struct result *r = *cache_slot(name, type, class);
    return r && r->type == type && r->class == class && now_ms() < r->expires && dns_name_eq(r->asked, name) ? r : NULL;
}

/* Takes over r's data. */
static void cache_store(struct result *r, uint32_t ttl)
{
    struct result **slot = cache_slot(r->asked, r->type, r->class), *copy = ttl && r->len <= MAX_CACHED ? malloc(sizeof *copy) : NULL;
    if (!copy) {
        free(r->data);
        return;
    }
    *copy = *r;
    copy->expires = r->stored + ttl * 1000ull;
    if (*slot)
        free((*slot)->data);
    free(*slot);
    *slot = copy;
}

/* ---- lookups ---- */

static void resolve(struct op *op);

static void finish_op(struct op *op, const struct result *r)
{
    if (!op->client->dead && r->error == ERR_NO_SUCH_RECORD && op->search) {
        op->search++;
        resolve(op);
        return;
    }
    deliver(op, r);
    free(op);
}

static void free_query(struct query *q)
{
    for (struct op *op; (op = q->ops);) {
        q->ops = op->next;
        free(op);
    }
    if (q->udp >= 0)
        close(q->udp);
    if (q->tcp >= 0)
        close(q->tcp);
    free(q->tcp_buf);
    free(q->records.data);
    free(q);
}

static void finish_query(struct query *q, int error, uint32_t ttl, int keep)
{
    struct result r = { .type = q->type, .class = q->class, .error = error, .stored = now_ms(), .ttl = ttl };
    struct op *ops = q->ops;
    uint32_t limit = error ? MAX_NEGATIVE_TTL : MAX_TTL;

    memcpy(r.asked, q->asked, sizeof r.asked);
    memcpy(r.name, q->name, sizeof r.name);
    r.data = q->records.data;
    r.len = q->records.len;
    if (r.len && (!error || q->records.min_ttl < ttl))
        ttl = q->records.min_ttl;
    q->records = (struct dns_records){ 0 };
    q->ops = NULL;
    q->done = 1;
    for (struct op *next; ops; ops = next) {
        next = ops->next;
        finish_op(ops, &r);
    }
    cache_store(&r, keep ? (ttl < limit ? ttl : limit) : 0);
}

static void close_tcp(struct query *q)
{
    if (q->tcp >= 0)
        close(q->tcp);
    q->tcp = -1;
    free(q->tcp_buf);
    q->tcp_buf = NULL;
}

static void attempt(struct query *q)
{
    static const int waits[] = { 150, 250, 500, 1000, 2000, 3000 };
    uint64_t now = now_ms();
    uint8_t msg[DNS_QUERY_MAX];

    if (q->tcp >= 0) {
        close_tcp(q);
        q->tcp_failed = 1;
    }
    if (now >= q->deadline) {
        finish_query(q, ERR_TIMEOUT, 0, 0);
        return;
    }
    if (!nservers)
        refresh_servers();
    if (!nservers) {
        q->next_at = now + NO_SERVER_MS;
        return;
    }
    unsigned all = (1u << nservers) - 1;
    if ((q->failed & all) == all)
        q->failed = 0;
    int i = (preferred + q->attempt) % nservers;
    while (q->failed & 1u << i)
        i = (i + 1) % nservers;
    const struct server *s = &servers[i];
    int wait = waits[q->attempt < 6 ? q->attempt : 5];
    q->attempt++;

    if (q->udp >= 0 && q->udp_family != s->addr.ss_family) {
        close(q->udp);
        q->udp = -1;
    }
    if (q->udp < 0) {
        q->udp = socket(s->addr.ss_family, SOCK_DGRAM, 0);
        q->udp_family = s->addr.ss_family;
        if (q->udp >= 0)
            prepare_fd(q->udp);
    }
    size_t len = dns_build_query(msg, q->id, q->name, q->type, q->class);
    int failed = q->udp < 0 || sendto(q->udp, msg, len, 0, (const struct sockaddr *)&s->addr, s->len) < 0;
    if (verbose)
        say("query %u, try %d: %s", q->id, q->attempt, failed ? strerror(errno) : "sent");
    if (failed) {
        /* The interface may not have its address yet. */
        if (wait > SEND_FAILED_MS)
            wait = SEND_FAILED_MS;
    }
    q->next_at = now + (uint64_t)wait < q->deadline ? now + (uint64_t)wait : q->deadline;
}

static void start_tcp(struct query *q, int server)
{
    const struct server *s = &servers[server];
    uint8_t msg[DNS_QUERY_MAX];
    size_t len = dns_build_query(msg, q->id, q->name, q->type, q->class);

    q->tcp = socket(s->addr.ss_family, SOCK_STREAM, 0);
    q->tcp_buf = malloc(len + 2);
    if (q->tcp >= 0)
        prepare_fd(q->tcp);
    if (q->tcp < 0 || !q->tcp_buf ||
        (connect(q->tcp, (const struct sockaddr *)&s->addr, s->len) && errno != EINPROGRESS)) {
        close_tcp(q);
        q->tcp_failed = 1;
        q->next_at = now_ms();
        return;
    }
    put16(q->tcp_buf, (unsigned)len);
    memcpy(q->tcp_buf + 2, msg, len);
    q->tcp_len = len + 2;
    q->tcp_pos = 0;
    q->tcp_reading = 0;
    q->tcp_server = server;
    q->next_at = now_ms() + TCP_MS < q->deadline ? now_ms() + TCP_MS : q->deadline;
}

static void ask_again(struct query *q)
{
    q->id = random16();
    q->attempt = q->rounds = 0;
    q->failed = 0;
    q->tcp_failed = 0;
    close_tcp(q);
    q->next_at = now_ms();
}

static void got_response(struct query *q, const uint8_t *msg, size_t len, int server, int over_tcp)
{
    uint32_t ttl;
    int rcode = dns_rcode(msg);

    if (rcode != 0 && rcode != 3) {
        q->failed |= 1u << server;
        unsigned all = (1u << nservers) - 1;
        if ((q->failed & all) != all) {
            close_tcp(q);
            q->next_at = now_ms();
        } else if (q->rounds++ == 0) {
            close_tcp(q);
            q->next_at = now_ms() + 100;
        } else {
            finish_query(q, ERR_NO_SUCH_RECORD, 0, 0);
        }
        return;
    }
    preferred = server;
    if (dns_truncated(msg) && !over_tcp && !q->tcp_failed) {
        if (q->tcp < 0)
            start_tcp(q, server);
        return;
    }
    size_t before = q->records.len;
    enum dns_status st = dns_read_answer(msg, len, q->name, q->type, q->class, &q->records, &ttl);
    if (st != DNS_FOUND && dns_truncated(msg))
        st = DNS_BROKEN;
    if (st == DNS_FOUND) {
        finish_query(q, 0, 0, !dns_truncated(msg));
    } else if (st == DNS_FOLLOW && ++q->follows <= MAX_FOLLOW) {
        ask_again(q);
    } else if (st == DNS_BROKEN) {
        q->records.len = before;
        q->failed |= 1u << server;
        close_tcp(q);
        q->next_at = now_ms() + 100;
        if (q->rounds++ > 2)
            finish_query(q, ERR_NO_SUCH_RECORD, 0, 0);
    } else {
        finish_query(q, ERR_NO_SUCH_RECORD, ttl, 1);
    }
}

static int same_address(const struct sockaddr_storage *a, const struct sockaddr_storage *b)
{
    if (a->ss_family != b->ss_family)
        return 0;
    const struct sockaddr_in *a4 = (const void *)a, *b4 = (const void *)b;
    const struct sockaddr_in6 *a6 = (const void *)a, *b6 = (const void *)b;
    return a->ss_family == AF_INET ? a4->sin_port == b4->sin_port && a4->sin_addr.s_addr == b4->sin_addr.s_addr
                                   : a6->sin6_port == b6->sin6_port && !memcmp(&a6->sin6_addr, &b6->sin6_addr, 16);
}

static void read_udp(struct query *q)
{
    uint8_t msg[4096];
    struct sockaddr_storage from;
    while (!q->done && q->udp >= 0) {
        socklen_t flen = sizeof from;
        ssize_t n = recvfrom(q->udp, msg, sizeof msg, 0, (struct sockaddr *)&from, &flen);
        if (n < 0)
            return;
        if (verbose)
            say("query %u: %ld bytes for %u", q->id, (long)n, n < 2 ? 0 : get16(msg));
        for (int i = 0; i < nservers; i++) {
            if (same_address(&from, &servers[i].addr)) {
                if (dns_is_response(msg, (size_t)n, q->id, q->name, q->type, q->class))
                    got_response(q, msg, (size_t)n, i, 0);
                break;
            }
        }
    }
}

static void run_tcp(struct query *q)
{
    int failed = 0;
    while (!q->tcp_reading) {
        ssize_t n = send(q->tcp, q->tcp_buf + q->tcp_pos, q->tcp_len - q->tcp_pos, MSG_NOSIGNAL);
        if (n < 0) {
            if (errno == EAGAIN || errno == EWOULDBLOCK || errno == ENOTCONN || errno == EINTR)
                return;
            failed = 1;
            break;
        }
        q->tcp_pos += (size_t)n;
        if (q->tcp_pos == q->tcp_len) {
            uint8_t *buf = realloc(q->tcp_buf, 2 + 65535);
            if (!buf) {
                failed = 1;
                break;
            }
            q->tcp_buf = buf;
            q->tcp_pos = 0;
            q->tcp_len = 2;
            q->tcp_reading = 1;
        }
    }
    while (!failed) {
        ssize_t n = recv(q->tcp, q->tcp_buf + q->tcp_pos, q->tcp_len - q->tcp_pos, 0);
        if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR))
            return;
        if (n <= 0) {
            failed = 1;
            break;
        }
        q->tcp_pos += (size_t)n;
        if (q->tcp_pos < q->tcp_len)
            continue;
        if (q->tcp_len == 2) {
            q->tcp_len += get16(q->tcp_buf);
            if (q->tcp_len > 2)
                continue;
        }
        size_t len = q->tcp_len - 2;
        if (!dns_is_response(q->tcp_buf + 2, len, q->id, q->name, q->type, q->class)) {
            failed = 1;
            break;
        }
        uint8_t *buf = q->tcp_buf;
        q->tcp_buf = NULL;
        close_tcp(q);
        got_response(q, buf + 2, len, q->tcp_server, 1);
        free(buf);
        return;
    }
    close_tcp(q);
    q->tcp_failed = 1;
    q->next_at = now_ms();
}

/* Looks up the op's name with its current search domain; the plain name comes last. */
static void resolve(struct op *op)
{
    uint8_t name[DNS_NAME_MAX];
    memcpy(name, op->name, sizeof name);
    while (op->search && op->search <= nsearches && dns_name_join(name, searches[op->search - 1]))
        op->search++;
    if (op->search > nsearches)
        op->search = 0;

    const struct result *hit = cache_find(name, op->type, op->class);
    if (hit) {
        finish_op(op, hit);
        return;
    }
    struct query *q = queries;
    while (q && (q->done || q->type != op->type || q->class != op->class || !dns_name_eq(q->asked, name)))
        q = q->next;
    if (!q) {
        struct result none = { .type = op->type, .class = op->class, .error = ERR_NO_MEMORY };
        q = nqueries < MAX_QUERIES ? calloc(1, sizeof *q) : NULL;
        if (!q) {
            memcpy(none.asked, name, sizeof name);
            memcpy(none.name, name, sizeof name);
            deliver(op, &none);
            free(op);
            return;
        }
        q->type = op->type;
        q->class = op->class;
        memcpy(q->asked, name, sizeof name);
        memcpy(q->name, name, sizeof name);
        q->udp = q->tcp = -1;
        q->id = random16();
        q->deadline = now_ms() + LOOKUP_MS;
        q->next = queries;
        queries = q;
        nqueries++;
        attempt(q);
    }
    op->next = q->ops;
    q->ops = op;
}

/* The name has been checked, so from here on every outcome is reported through a reply. */
static void start_op(struct client *c, const uint8_t context[8], uint8_t reply, uint32_t flags,
                     uint32_t ifindex, const uint8_t *name, int rooted, int type, int class)
{
    struct result r = { .type = type, .class = class, .stored = now_ms() };
    struct dns_records found = { 0 };
    struct op *op = calloc(1, sizeof *op);
    if (!op) {
        client_dies(c);
        return;
    }
    op->client = c;
    memcpy(op->context, context, 8);
    op->reply = reply;
    op->flags = flags;
    op->type = type;
    op->class = class;
    memcpy(op->name, name, dns_name_len(name));

    int suppressed = type == T_AAAA && flags & FLAG_SUPPRESS_UNUSABLE && !ipv6_usable();
    if (answer_locally(name, type, class, &found) || ifindex == IFINDEX_LOCAL_ONLY || suppressed) {
        memcpy(r.asked, op->name, sizeof r.asked);
        memcpy(r.name, op->name, sizeof r.name);
        r.data = found.data;
        r.len = found.len;
        r.error = found.len ? 0 : ERR_NO_SUCH_RECORD;
        r.ttl = HOSTS_TTL;
        if (suppressed)
            op->flags |= FLAG_INTERMEDIATES;
        deliver(op, &r);
        free(found.data);
        free(op);
        return;
    }
    if (!rooted && (type == T_A || type == T_AAAA) && name[0] && !name[1 + name[0]] && nsearches)
        op->search = 1;
    resolve(op);
}

static void cancel(struct client *c, const uint8_t *context)
{
    for (struct query *q = queries; q; q = q->next) {
        for (struct op **p = &q->ops; *p;) {
            struct op *op = *p;
            if (op->client == c && (!context || !memcmp(op->context, context, 8))) {
                *p = op->next;
                free(op);
            } else {
                p = &op->next;
            }
        }
    }
}

/* ---- requests ---- */

struct reader {
    const uint8_t *p, *end;
    int bad;
};

static const uint8_t *take(struct reader *r, size_t n)
{
    if (r->bad || (size_t)(r->end - r->p) < n) {
        r->bad = 1;
        return NULL;
    }
    r->p += n;
    return r->p - n;
}

static uint32_t take32(struct reader *r)
{
    const uint8_t *p = take(r, 4);
    return p ? get32(p) : 0;
}

static int take16(struct reader *r)
{
    const uint8_t *p = take(r, 2);
    return p ? (int)get16(p) : 0;
}

static const char *take_string(struct reader *r)
{
    const uint8_t *nul = r->bad ? NULL : memchr(r->p, 0, (size_t)(r->end - r->p));
    if (!nul) {
        r->bad = 1;
        return "";
    }
    return (const char *)take(r, (size_t)(nul - r->p) + 1);
}

static int connect_error_socket(const char *path)
{
    struct sockaddr_un sun = { .sun_family = AF_UNIX };
    if (strlen(path) >= sizeof sun.sun_path)
        return -1;
    strcpy(sun.sun_path, path);
    int s = socket(AF_UNIX, SOCK_STREAM, 0);
    if (s < 0)
        return -1;
    prepare_fd(s);
    if (connect(s, (struct sockaddr *)&sun, sizeof sun)) {
        close(s);
        return -1;
    }
    return s;
}

static void send_status(struct client *c, uint32_t ipc_flags, const uint8_t context[8], int error_fd, int error)
{
    uint8_t v[4], *p;
    if (error_fd >= 0) {
        put32(v, (uint32_t)error);
        send(error_fd, v, 4, MSG_NOSIGNAL);
        close(error_fd);
    } else if (!(ipc_flags & IPC_NO_ERROR_SOCKET)) {
        if ((p = reserve(c, 4)))
            put32(p, (uint32_t)error);
    } else if (error && (p = reserve(c, HEADER + 18))) {
        p = put_header(p, REPLY_ERROR, context, 18);
        memset(p, 0, 18);
        put32(p + 8, (uint32_t)error);
    }
}

static int parse_name(const char *text, uint8_t name[DNS_NAME_MAX], int *rooted)
{
    size_t n = strlen(text);
    *rooted = n && text[n - 1] == '.';
    return dns_name_from_text(text, name) > 0 ? 0 : -1;
}

static void handle_request(struct client *c, const uint8_t *msg, size_t len)
{
    struct reader r = { msg + HEADER, msg + len, 0 };
    uint32_t ipc_flags = get32(msg + 8), op = get32(msg + 12), flags = 0, ifindex = 0;
    const uint8_t *context = msg + 16;
    uint8_t name[DNS_NAME_MAX];
    int error_fd = -1, error = 0, rooted = 0, type = 0, class = C_IN;

    if (op == REQ_CANCEL) {
        cancel(c, context);
        return;
    }
    if (op < REQ_CONNECTION || op > REQ_DELEGATE || c->busy) {
        client_dies(c);
        return;
    }
    if (c->shared && !(ipc_flags & IPC_NO_ERROR_SOCKET)) {
        /* An empty path means that a socket for the error code came with the last byte. */
        const char *path = take_string(&r);
        if (*path) {
            error_fd = connect_error_socket(path);
        } else if (!r.bad && c->nfds) {
            error_fd = c->fds[0];
            memmove(c->fds, c->fds + 1, (size_t)--c->nfds * sizeof *c->fds);
        }
        if (error_fd < 0) {
            client_dies(c);
            return;
        }
    }

    switch (op) {
    case REQ_CONNECTION:
    case REQ_DELEGATE:
        c->shared = 1;
        send_status(c, ipc_flags, context, error_fd, 0);
        return;
    case REQ_GETPROPERTY: {
        const char *what = take_string(&r);
        uint8_t v[12];
        int known = !r.bad && !strcmp(what, "DaemonVersion");
        put32(put32(put32(v, known ? 0 : (uint32_t)ERR_BAD_PARAM), 4), DAEMON_VERSION);
        uint8_t *p = reserve(c, known ? 12 : 4);
        if (p)
            memcpy(p, v, known ? 12 : 4);
        if (error_fd >= 0)
            close(error_fd);
        return;
    }
    case REQ_QUERY: {
        flags = take32(&r);
        ifindex = take32(&r);
        const char *text = take_string(&r);
        type = take16(&r);
        class = take16(&r);
        if (r.bad || parse_name(text, name, &rooted))
            error = ERR_BAD_PARAM;
        break;
    }
    case REQ_ADDRINFO: {
        flags = take32(&r);
        ifindex = take32(&r);
        type = (int)take32(&r);
        const char *text = take_string(&r);
        if (r.bad || type & ~(PROTO_IPV4 | PROTO_IPV6) || parse_name(text, name, &rooted) || !name[0])
            error = ERR_BAD_PARAM;
        if (!type)
            flags |= FLAG_SUPPRESS_UNUSABLE;
        break;
    }
    default:
        error = ERR_UNSUPPORTED;
    }
    send_status(c, ipc_flags, context, error_fd, error);
    if (!c->shared)
        c->busy = 1;
    if (error || ipc_flags & IPC_NO_REPLY)
        return;
    refresh_servers();
    if (op == REQ_QUERY) {
        start_op(c, context, REPLY_QUERY, flags, ifindex, name, rooted, type, class);
    } else {
        if (!type || type & PROTO_IPV6)
            start_op(c, context, REPLY_ADDRINFO, flags, ifindex, name, rooted, T_AAAA, C_IN);
        if (!type || type & PROTO_IPV4)
            start_op(c, context, REPLY_ADDRINFO, flags, ifindex, name, rooted, T_A, C_IN);
    }
}

static void read_client(struct client *c)
{
    for (int rounds = 0; rounds < 16 && !c->dead; rounds++) {
        if (c->in_cap - c->in_len < 1024) {
            size_t cap = c->in_cap ? c->in_cap * 2 : 2048;
            uint8_t *p = realloc(c->in, cap);
            if (!p) {
                client_dies(c);
                return;
            }
            c->in = p;
            c->in_cap = cap;
        }
        union {
            struct cmsghdr align;
            char buf[CMSG_SPACE(MAX_FDS * sizeof(int))];
        } control;
        struct iovec iov = { c->in + c->in_len, c->in_cap - c->in_len };
        struct msghdr m = { .msg_iov = &iov, .msg_iovlen = 1, .msg_control = &control, .msg_controllen = sizeof control };
        ssize_t n = recvmsg(c->fd, &m, 0);
        if (n < 0 && errno == EINTR)
            continue;
        if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK))
            return;
        if (n >= 0 && m.msg_controllen >= sizeof(struct cmsghdr)) {
            for (struct cmsghdr *h = CMSG_FIRSTHDR(&m); h; h = CMSG_NXTHDR(&m, h)) {
                if (h->cmsg_level != SOL_SOCKET || h->cmsg_type != SCM_RIGHTS)
                    continue;
                size_t count = (h->cmsg_len - CMSG_LEN(0)) / sizeof(int);
                for (size_t i = 0; i < count; i++) {
                    int fd;
                    memcpy(&fd, CMSG_DATA(h) + i * sizeof fd, sizeof fd);
                    if (c->nfds < MAX_FDS) {
                        prepare_fd(fd);
                        c->fds[c->nfds++] = fd;
                    } else {
                        close(fd);
                    }
                }
            }
        }
        if (n <= 0) {
            client_dies(c);
            return;
        }
        c->in_len += (size_t)n;

        size_t off = 0;
        while (!c->dead && c->in_len - off >= HEADER) {
            const uint8_t *msg = c->in + off;
            size_t body = get32(msg + 4);
            if (get32(msg) != 1 || body > MAX_BODY) {
                client_dies(c);
                return;
            }
            if (c->in_len - off < HEADER + body)
                break;
            handle_request(c, msg, HEADER + body);
            off += HEADER + body;
        }
        memmove(c->in, c->in + off, c->in_len - off);
        c->in_len -= off;
    }
}

/* ---- main loop ---- */

static int accept_clients(int listener)
{
    for (int i = 0; i < 64; i++) {
        int fd = accept(listener, NULL, NULL);
        if (fd < 0) {
            if (errno == EMFILE || errno == ENFILE)
                poll(NULL, 0, 10);
            return i == 0 && errno != EAGAIN && errno != EINTR ? errno : 0;
        }
        struct client *c = calloc(1, sizeof *c);
        if (!c) {
            close(fd);
            return 0;
        }
        prepare_fd(fd);
        c->fd = fd;
        c->next = clients;
        clients = c;
    }
    return 0;
}

static void sweep(void)
{
    for (struct client **p = &clients; *p;) {
        struct client *c = *p;
        flush(c);
        if (!c->dead) {
            p = &c->next;
            continue;
        }
        *p = c->next;
        cancel(c, NULL);
        while (c->nfds)
            close(c->fds[--c->nfds]);
        close(c->fd);
        free(c->in);
        free(c->out);
        free(c);
    }
    for (struct query **p = &queries; *p;) {
        struct query *q = *p;
        if (!q->done) {
            p = &q->next;
            continue;
        }
        *p = q->next;
        nqueries--;
        free_query(q);
    }
}

static int listen_at(const char *path)
{
    struct sockaddr_un sun = { .sun_family = AF_UNIX };
    char dir[sizeof sun.sun_path];
    if (strlen(path) >= sizeof sun.sun_path) {
        say("%s: path too long", path);
        return -1;
    }
    strcpy(sun.sun_path, path);
    strcpy(dir, path);
    char *slash = strrchr(dir, '/');
    if (slash && slash != dir) {
        *slash = 0;
        mkdir(dir, 0755);
    }
    int s = socket(AF_UNIX, SOCK_STREAM, 0);
    unlink(path);
#ifdef __APPLE__
    /* Connecting to a full queue fails at once on macOS, and the default limit is 128. */
    int most = 1024;
    sysctlbyname("kern.ipc.somaxconn", NULL, NULL, &most, sizeof most);
#endif
    if (s < 0 || bind(s, (struct sockaddr *)&sun, sizeof sun) || chmod(path, 0666) || listen(s, 1024)) {
        say("%s: %s", path, strerror(errno));
        if (s >= 0)
            close(s);
        return -1;
    }
    prepare_fd(s);
    return s;
}

static int serve(int listener, const char *path)
{
    int refused = 0;
    struct pollfd *fds = NULL;
    size_t cap = 0;
    for (;;) {
        size_t n = 1, need = 1;
        uint64_t now = now_ms(), wake = UINT64_MAX;
        for (struct client *c = clients; c; c = c->next)
            need++;
        need += 2 * (size_t)nqueries;
        if (need > cap) {
            struct pollfd *p = realloc(fds, need * 2 * sizeof *p);
            if (!p) {
                say("out of memory");
                return 1;
            }
            fds = p;
            cap = need * 2;
        }
        fds[0] = (struct pollfd){ .fd = listener, .events = POLLIN };
        for (struct client *c = clients; c; c = c->next)
            fds[n++] = (struct pollfd){ .fd = c->fd, .events = (short)(POLLIN | (c->out_pos < c->out_len ? POLLOUT : 0)) };
        for (struct query *q = queries; q; q = q->next) {
            fds[n++] = (struct pollfd){ .fd = q->udp, .events = POLLIN };
            fds[n++] = (struct pollfd){ .fd = q->tcp, .events = q->tcp_reading ? POLLIN : POLLOUT };
            if (q->next_at < wake)
                wake = q->next_at;
        }
        int timeout = wake == UINT64_MAX ? -1 : wake <= now ? 0 : (int)(wake - now);
        if (poll(fds, (nfds_t)n, timeout) < 0) {
            if (errno == EINTR)
                continue;
            say("poll: %s", strerror(errno));
            return 1;
        }

        /* New clients and queries go to the front of their lists, before these. */
        size_t i = 1;
        struct client *c = clients;
        struct query *q = queries;
        int failed = fds[0].revents ? accept_clients(listener) : 0;
        refused = failed ? refused + 1 : 0;
        if (refused == 3) {
            /* Seen on macOS 11.0 to 11.2: a listener whose accept fails for good, while poll goes on calling. */
            say("%s: %s, opened anew", path, strerror(failed));
            close(listener);
            if ((listener = listen_at(path)) < 0)
                return 1;
        }
        for (; c; c = c->next, i++)
            if (fds[i].revents & ~POLLOUT)
                read_client(c);
        now = now_ms();
        for (; q; q = q->next, i += 2) {
            if (!q->done && fds[i].revents)
                read_udp(q);
            if (!q->done && q->tcp >= 0 && q->tcp == fds[i + 1].fd && fds[i + 1].revents)
                run_tcp(q);
            if (!q->done && q->next_at <= now)
                attempt(q);
        }
        sweep();
    }
}

/* init opens the socket before the first command can run, so that a lookup waits for this service in place of failing. */
int dns_listener = -1;

int dns_listen(void)
{
    return dns_listener = listen_at("/var/run/mDNSResponder");
}

/* The first lookup on a system takes long, for the libraries that getaddrinfo loads. One that nobody waits
 * for has them in memory for the first that somebody does. */
static void first_lookup(void)
{
    signal(SIGCHLD, SIG_IGN);
    if (fork())
        return;
    nice(10);
    usleep(200000);
    struct addrinfo hints = { .ai_family = AF_INET, .ai_socktype = SOCK_STREAM }, *list;
    int failed = getaddrinfo("first.localhost", "80", &hints, &list);
    if (verbose)
        say("first lookup: %d", failed);
    _exit(0);
}

int dns_main(int argc, char **argv)
{
    int look = 0;
    const char *path = "/var/run/mDNSResponder";
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i], *v = i + 1 < argc ? argv[i + 1] : NULL;
        if (!strcmp(a, "-v")) {
            verbose = 1;
            continue;
        }
        if (!strcmp(a, "--look")) {
            look = 1;
            continue;
        }
        if (v && !strcmp(a, "--socket")) {
            path = v;
        } else if (v && !strcmp(a, "--resolv")) {
            resolv.path = v;
        } else if (v && !strcmp(a, "--hosts")) {
            hosts.path = v;
        } else if (v && !strcmp(a, "--upstream") && nservers < MAX_SERVERS && !parse_server(v, &servers[nservers])) {
            nservers++;
            fixed_servers = 1;
        } else {
            fprintf(stderr, "usage: dns [--upstream IP[:PORT]]... [--socket PATH] [--resolv FILE] [--hosts FILE] [--look] [-v]\n");
            return 64;
        }
        i++;
    }
    signal(SIGPIPE, SIG_IGN);
    struct rlimit lim;
    if (!getrlimit(RLIMIT_NOFILE, &lim) && lim.rlim_cur < 10240) {
        lim.rlim_cur = lim.rlim_max < 10240 ? lim.rlim_max : 10240;
        setrlimit(RLIMIT_NOFILE, &lim);
    }
    int listener = dns_listener >= 0 ? dns_listener : listen_at(path);
    if (listener < 0)
        return 1;
    refresh_servers();
    say("listening on %s, %d server%s", path, nservers, nservers == 1 ? "" : "s");
    if (look)
        first_lookup();
    return serve(listener, path);
}
