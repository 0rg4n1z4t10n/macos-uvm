/*
 * Runs Apple's own dns_sd client library (built outside this repository) against dns.c; driven by
 * test_dns.py. "gai" makes the calls Libinfo's getaddrinfo makes, in its order and with its rules
 * for when an answer is complete.
 */
#include <dns_sd.h>

#include <arpa/inet.h>
#include <poll.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#ifdef __linux__
int issetugid(void) { return 0; }
#endif

#define MAX_ADDRS 64

struct ctx {
    struct ctx *next;
    DNSServiceRef sd;
    int type, last_type, naddrs, naliases, calls;
    DNSServiceFlags flags;
    DNSServiceErrorType error;
    char addrs[MAX_ADDRS][INET6_ADDRSTRLEN], name[kDNSServiceMaxDomainName], alias[8][kDNSServiceMaxDomainName];
};

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static DNSServiceRef shared;
static struct ctx *in_flight;

static double now(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e3 + (double)ts.tv_nsec / 1e6;
}

static void on_record(DNSServiceRef sd, DNSServiceFlags flags, uint32_t ifi, DNSServiceErrorType err, const char *name,
                      uint16_t type, uint16_t class, uint16_t len, const void *data, uint32_t ttl, void *arg)
{
    struct ctx *c = arg;
    (void)sd, (void)ifi, (void)class, (void)ttl;
    c->calls++;
    c->flags = flags;
    c->error = err;
    c->last_type = type;
    if (!(flags & kDNSServiceFlagsMoreComing))
        for (struct ctx *p = in_flight; p; p = p->next)
            p->flags &= ~kDNSServiceFlagsMoreComing;
    if (err)
        return;
    if (type == kDNSServiceType_CNAME && c->naliases < 8)
        snprintf(c->alias[c->naliases++], sizeof c->alias[0], "%s", name);
    if (type == c->type && len == (type == kDNSServiceType_A ? 4 : 16) && c->naddrs < MAX_ADDRS) {
        snprintf(c->name, sizeof c->name, "%s", name);
        inet_ntop(type == kDNSServiceType_A ? AF_INET : AF_INET6, data, c->addrs[c->naddrs++], INET6_ADDRSTRLEN);
    }
}

static int complete(const struct ctx *c)
{
    return !(c->flags & kDNSServiceFlagsMoreComing) && c->last_type == c->type && c->naddrs > 0;
}

static int gai(const char *name, int family, DNSServiceFlags extra, struct ctx c[2], int *n)
{
    DNSServiceErrorType err = 0;
    double end = now() + 35000, start = now();
    int all = 0;

    memset(c, 0, 2 * sizeof *c);
    *n = 0;
    pthread_mutex_lock(&lock);
    if (!shared && (err = DNSServiceCreateConnection(&shared))) {
        pthread_mutex_unlock(&lock);
        return err;
    }
    for (int i = 0; i < 2 && !err; i++) {
        if ((family == 4 && i) || (family == 6 && !i))
            continue;
        struct ctx *x = &c[(*n)++];
        x->type = i ? kDNSServiceType_AAAA : kDNSServiceType_A;
        x->sd = shared;
        err = DNSServiceQueryRecord(&x->sd, extra | kDNSServiceFlagsShareConnection | kDNSServiceFlagsReturnIntermediates |
                                    kDNSServiceFlagsTimeout, 0, name, (uint16_t)x->type, kDNSServiceClass_IN, on_record, x);
        x->next = in_flight;
        in_flight = x;
    }
    int fd = DNSServiceRefSockFD(shared);
    pthread_mutex_unlock(&lock);

    while (!err && !all && now() < end) {
        /* Another thread may have read this one's answer, so it can't rely on the socket alone. */
        struct pollfd p = { fd, POLLIN, 0 };
        poll(&p, 1, 5);
        pthread_mutex_lock(&lock);
        if (poll(&p, 1, 0) > 0)
            err = DNSServiceProcessResult(shared);
        all = 1;
        for (int i = 0; i < *n; i++) {
            int done = c[i].error || complete(&c[i]);
            all &= done;
            if (done && c[i].type == kDNSServiceType_A && !c[i].error) {
                double limit = now() + (now() - start) * 2 + 5000;
                end = limit < end ? limit : end;
            }
        }
        pthread_mutex_unlock(&lock);
    }

    pthread_mutex_lock(&lock);
    for (int i = 0; i < *n; i++) {
        if (c[i].sd)
            DNSServiceRefDeallocate(c[i].sd);
        for (struct ctx **p = &in_flight; *p; p = &(*p)->next)
            if (*p == &c[i]) {
                *p = c[i].next;
                break;
            }
    }
    pthread_mutex_unlock(&lock);
    return err;
}

static void print_gai(const char *name, int family, DNSServiceFlags extra)
{
    struct ctx *c = calloc(2, sizeof *c);
    int n;
    double t = now();
    int err = gai(name, family, extra, c, &n);
    printf("%s err=%d ms=%.1f", name, err, now() - t);
    for (int i = 0; i < n; i++) {
        printf(" %s:%d", c[i].type == kDNSServiceType_A ? "A" : "AAAA", c[i].error);
        for (int j = 0; j < c[i].naliases; j++)
            printf(" alias=%s", c[i].alias[j]);
        if (c[i].naddrs)
            printf(" name=%s", c[i].name);
        for (int j = 0; j < c[i].naddrs; j++)
            printf(" %s", c[i].addrs[j]);
    }
    puts("");
    fflush(stdout);
    free(c);
}

struct job {
    int first, count, good;
    const char *domain;
};

static void *work(void *arg)
{
    struct job *j = arg;
    struct ctx *c = calloc(2, sizeof *c);
    for (int i = 0; i < j->count; i++) {
        char name[256], want[32];
        int k = j->first + i, n;
        snprintf(name, sizeof name, "h%d.%s", k, j->domain);
        snprintf(want, sizeof want, "10.%d.%d.%d", k >> 16 & 255, k >> 8 & 255, k & 255);
        if (!gai(name, 0, 0, c, &n) && c[0].naddrs == 1 && !strcmp(c[0].addrs[0], want) && c[1].naddrs == 1)
            j->good++;
    }
    free(c);
    return NULL;
}

static void run_threads(int threads, int count, const char *domain)
{
    pthread_t t[256];
    struct job *jobs = calloc((size_t)threads, sizeof *jobs);
    double start = now();
    int good = 0;
    for (int i = 0; i < threads; i++) {
        jobs[i] = (struct job){ i * count, count, 0, domain };
        pthread_create(&t[i], NULL, work, &jobs[i]);
    }
    for (int i = 0; i < threads; i++) {
        pthread_join(t[i], NULL);
        good += jobs[i].good;
    }
    printf("good=%d of %d ms=%.1f\n", good, threads * count, now() - start);
    free(jobs);
}

static int last_seen;

static void show_record(DNSServiceRef sd, DNSServiceFlags flags, uint32_t ifi, DNSServiceErrorType err, const char *name,
                        uint16_t type, uint16_t class, uint16_t len, const void *data, uint32_t ttl, void *arg)
{
    (void)sd, (void)arg;
    printf("record flags=%x if=%u err=%d name=%s type=%d class=%d ttl=%u data=", flags, ifi, err, name, type, class, ttl);
    for (int i = 0; i < len; i++)
        printf("%02x", ((const uint8_t *)data)[i]);
    puts("");
    last_seen = !(flags & kDNSServiceFlagsMoreComing);
}

static void show_addr(DNSServiceRef sd, DNSServiceFlags flags, uint32_t ifi, DNSServiceErrorType err, const char *name,
                      const struct sockaddr *sa, uint32_t ttl, void *arg)
{
    char text[INET6_ADDRSTRLEN] = "";
    (void)sd, (void)arg;
    inet_ntop(sa->sa_family, sa->sa_family == AF_INET ? (const void *)&((const struct sockaddr_in *)sa)->sin_addr
                                                      : (const void *)&((const struct sockaddr_in6 *)sa)->sin6_addr, text, sizeof text);
    printf("addr flags=%x if=%u err=%d name=%s %s ttl=%u\n", flags, ifi, err, name, text, ttl);
}

static void pump(DNSServiceRef sd, int ms)
{
    double end = now() + ms;
    struct pollfd p = { DNSServiceRefSockFD(sd), POLLIN, 0 };
    while (now() < end && poll(&p, 1, (int)(end - now()) + 1) > 0) {
        int err = DNSServiceProcessResult(sd);
        if (err) {
            printf("process err=%d\n", err);
            return;
        }
    }
}

static int hits[1024];
static void count_record(DNSServiceRef sd, DNSServiceFlags flags, uint32_t ifi, DNSServiceErrorType err, const char *name,
                         uint16_t type, uint16_t class, uint16_t len, const void *data, uint32_t ttl, void *arg)
{
    (void)sd, (void)flags, (void)ifi, (void)name, (void)type, (void)class, (void)len, (void)data, (void)ttl;
    hits[(intptr_t)arg] += err ? 1000 : 1;
}

/* Starts n lookups on one connection, cancels every other one at once, and counts the answers. */
static void run_cancel(int n, const char *domain)
{
    DNSServiceRef main_ref, *refs = calloc((size_t)n, sizeof *refs);
    int err = DNSServiceCreateConnection(&main_ref), kept = 0, wrong = 0;
    for (int i = 0; i < n && !err; i++) {
        char name[256];
        snprintf(name, sizeof name, "h%d.%s", i, domain);
        refs[i] = main_ref;
        err = DNSServiceQueryRecord(&refs[i], kDNSServiceFlagsShareConnection, 0, name, kDNSServiceType_A, 1, count_record,
                                    (void *)(intptr_t)i);
    }
    for (int i = 0; i < n && !err; i += 2)
        DNSServiceRefDeallocate(refs[i]);
    if (!err)
        pump(main_ref, 1500);
    for (int i = 0; i < n; i++) {
        kept += i % 2 && hits[i] == 1;
        wrong += i % 2 ? hits[i] != 1 : hits[i] != 0;
    }
    printf("err=%d kept=%d wrong=%d\n", err, kept, wrong);
    DNSServiceRefDeallocate(main_ref);
    free(refs);
}

static void on_browse(DNSServiceRef sd, DNSServiceFlags flags, uint32_t ifi, DNSServiceErrorType err, const char *name,
                      const char *type, const char *domain, void *arg)
{
    (void)sd, (void)flags, (void)ifi, (void)err, (void)name, (void)type, (void)domain, (void)arg;
}

int main(int argc, char **argv)
{
    const char *cmd = argc > 1 ? argv[1] : "";
    DNSServiceRef sd = NULL;
    int err;

    if (!strcmp(cmd, "gai")) {
        for (int i = 4; i < argc; i++)
            print_gai(argv[i], atoi(argv[2]), (DNSServiceFlags)strtoul(argv[3], NULL, 0));
    } else if (!strcmp(cmd, "threads") && argc == 5) {
        run_threads(atoi(argv[2]), atoi(argv[3]), argv[4]);
    } else if (!strcmp(cmd, "query") && argc == 7) {
        err = DNSServiceQueryRecord(&sd, (DNSServiceFlags)strtoul(argv[2], NULL, 0), (uint32_t)strtoul(argv[3], NULL, 0),
                                    argv[4], (uint16_t)atoi(argv[5]), 1, show_record, NULL);
        printf("start err=%d\n", err);
        if (!err)
            pump(sd, atoi(argv[6]));
    } else if (!strcmp(cmd, "addrinfo") && argc == 6) {
        err = DNSServiceGetAddrInfo(&sd, (DNSServiceFlags)strtoul(argv[2], NULL, 0), 0, (uint32_t)atoi(argv[3]), argv[4],
                                    show_addr, NULL);
        printf("start err=%d\n", err);
        if (!err)
            pump(sd, atoi(argv[5]));
    } else if (!strcmp(cmd, "cancel") && argc == 4) {
        run_cancel(atoi(argv[2]), argv[3]);
    } else if (!strcmp(cmd, "other")) {
        uint32_t version = 0, size = sizeof version;
        err = DNSServiceGetProperty("DaemonVersion", &version, &size);
        printf("version err=%d %u\n", err, version);
        printf("property err=%d\n", DNSServiceGetProperty("Nonsense", &version, &size));
        printf("browse err=%d\n", DNSServiceBrowse(&sd, 0, 0, "_http._tcp", "", on_browse, NULL));
        DNSServiceRef conn, sub;
        printf("connection err=%d\n", DNSServiceCreateConnection(&conn));
        sub = conn;
        printf("shared browse err=%d\n", DNSServiceBrowse(&sub, kDNSServiceFlagsShareConnection, 0, "_http._tcp", "", on_browse, NULL));
        sub = conn;
        printf("bad name err=%d\n", DNSServiceQueryRecord(&sub, kDNSServiceFlagsShareConnection, 0, "a..b", 1, 1, show_record, NULL));
        sub = conn;
        printf("after errors err=%d\n", DNSServiceQueryRecord(&sub, kDNSServiceFlagsShareConnection, 0, "localhost", 1, 1, show_record, NULL));
        pump(conn, 100);
    } else {
        return 64;
    }
    return 0;
}
