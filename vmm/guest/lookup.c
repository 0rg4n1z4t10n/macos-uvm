/*
 * Test tool, not part of uvm-init: shows what name lookups do on this system, and how long they take.
 *   lookup [-p COUNT] NAME...
 *   lookup -t NAME   says "started", "lookup", "connected" and "answer" as soon as the name is found, a TCP connection
 *                    to its port 80 is open and an HTTP request is answered; tries until then.
 * Every check runs in its own process, so that one that hangs or crashes is reported as that.
 */
#include "uvm.h"

#include <arpa/inet.h>
#include <dlfcn.h>
#include <errno.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netdb.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define LIMIT_S 40

static double now(void)
{
#if UVM_OLD
    return (double)uptime_ns() / 1e6;
#else
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e3 + (double)ts.tv_nsec / 1e6;
#endif
}

static void in_child(const char *what, void (*fn)(const char *), const char *arg)
{
    fflush(stdout);
    pid_t pid = fork();
    if (pid == 0) {
        alarm(LIMIT_S);
        fn(arg);
        fflush(stdout);
        _exit(0);
    }
    int st = 0;
    if (pid < 0 || waitpid(pid, &st, 0) != pid)
        printf("%s: %s\n", what, strerror(errno));
    else if (WIFSIGNALED(st))
        printf("%s %s: %s\n", what, arg, WTERMSIG(st) == SIGALRM ? "HUNG" : strsignal(WTERMSIG(st)));
}

static void show(const char *what, const char *name, int flags)
{
    struct addrinfo hints = { .ai_socktype = SOCK_STREAM, .ai_flags = flags }, *list = NULL;
    char host[NI_MAXHOST];
    double t = now();
    errno = 0;
    int rc = getaddrinfo(name, "443", &hints, &list), err = errno;
    printf("%-22s %s: %.2f ms, %d (%s)", what, name, now() - t, rc, rc ? gai_strerror(rc) : "ok");
    if (rc == EAI_SYSTEM)
        printf(" errno %d (%s)", err, strerror(err));
    for (struct addrinfo *a = list; a; a = a->ai_next)
        if (!getnameinfo(a->ai_addr, a->ai_addrlen, host, sizeof host, NULL, 0, NI_NUMERICHOST))
            printf(" %s", host);
    puts("");
    if (list)
        freeaddrinfo(list);
}

static void check_getaddrinfo(const char *name)
{
    show("getaddrinfo", name, 0);
    show("getaddrinfo again", name, 0);
    show("getaddrinfo ADDRCONFIG", name, AI_ADDRCONFIG);
}

static void check_gethostbyname(const char *name)
{
    double t = now();
    struct hostent *h = gethostbyname(name);
    printf("%-22s %s: %.2f ms, %s\n", "gethostbyname", name, now() - t, h ? h->h_name : hstrerror(h_errno));
}

static void check_reverse(const char *address)
{
    struct sockaddr_in sin = { .sin_family = AF_INET };
    char host[NI_MAXHOST] = "";
#ifdef __APPLE__
    sin.sin_len = sizeof sin;
#endif
    inet_pton(AF_INET, address, &sin.sin_addr);
    double t = now();
    int rc = getnameinfo((struct sockaddr *)&sin, sizeof sin, host, sizeof host, NULL, 0, NI_NAMEREQD);
    printf("%-22s %s: %.2f ms, %d %s\n", "getnameinfo", address, now() - t, rc, rc ? gai_strerror(rc) : host);
}

/* res_query reads /etc/resolv.conf or asks configd; it doesn't go through mDNSResponder's socket. */
static void check_res_query(const char *name)
{
    void *lib = dlopen("/usr/lib/libresolv.9.dylib", RTLD_LAZY);
    int (*query)(const char *, int, int, unsigned char *, int) = NULL;
    unsigned char answer[4096];
    if (lib)
        *(void **)&query = dlsym(lib, "res_9_query");
    if (!query) {
        puts("res_query              not available");
        return;
    }
    double t = now();
    int n = query(name, 1, 1, answer, sizeof answer);
    printf("%-22s %s: %.2f ms, %d bytes\n", "res_query", name, now() - t, n);
}

/* One question to the first server in /etc/resolv.conf, over a socket that is left as it is, bound or connected. */
static void check_udp(const char *name)
{
    static const char *const kinds[] = { "plain", "bound", "connected", "as libresolv does" };
    static const unsigned char head[12] = { 0x12, 0x34, 1, 0, 0, 1 };
    struct sockaddr_in to = { .sin_family = AF_INET, .sin_port = htons(53) }, any = { .sin_family = AF_INET };
    char line[256], server[64] = "";
    FILE *f = fopen("/etc/resolv.conf", "r");
    while (f && !server[0] && fgets(line, sizeof line, f))
        sscanf(line, "nameserver %63s", server);
    if (f)
        fclose(f);
    if (inet_pton(AF_INET, server, &to.sin_addr) != 1)
        return;
#ifdef __APPLE__
    to.sin_len = any.sin_len = sizeof to;
#endif
    for (int i = 0; i < 4; i++) {
        unsigned char m[1024];
        size_t n = sizeof head;
        memcpy(m, head, n);
        for (const char *p = name; *p; p += strcspn(p, "."), p += *p == '.') {
            size_t l = strcspn(p, ".");
            if (n + l + 6 > sizeof m)
                return;
            m[n++] = (unsigned char)l;
            memcpy(m + n, p, l);
            n += l;
        }
        memcpy(m + n, "\0\0\1\0\1", 5);
        n += 5;
        int s = socket(AF_INET, SOCK_DGRAM, 0), bad = 0, on = 1;
        socklen_t len = sizeof any;
        struct pollfd wait = { .fd = s, .events = POLLIN };
        if (i == 3) {
            any.sin_port = htons((uint16_t)(49152 + getpid() * 7 % 16000));
#ifdef __APPLE__
            setsockopt(s, IPPROTO_IP, IP_RECVIF, &on, sizeof on);
#endif
        }
        if (i & 1)
            bad = bind(s, (struct sockaddr *)&any, sizeof any);
        if (i & 2)
            bad |= connect(s, (struct sockaddr *)&to, sizeof to);
        (void)on;
        double t = now();
        errno = 0;
        ssize_t sent = bad ? -1 : i >= 2 ? send(s, m, n, 0) : sendto(s, m, n, 0, (struct sockaddr *)&to, sizeof to);
        int err = errno, ready = sent < 0 ? 0 : poll(&wait, 1, 2000);
        ssize_t got = recv(s, m, sizeof m, MSG_DONTWAIT);
        getsockname(s, (struct sockaddr *)&any, &len);
        printf("udp %-18s %s: %.2f ms from port %d, sent %ld (%s), poll %d, got %ld\n", kinds[i], name, now() - t, ntohs(any.sin_port), (long)sent, strerror(err), ready, (long)got);
        any.sin_port = 0;
        close(s);
    }
}

static void *resolve_one(void *arg)
{
    struct addrinfo hints = { .ai_socktype = SOCK_STREAM }, *list = NULL;
    int rc = getaddrinfo(arg, "443", &hints, &list);
    if (list)
        freeaddrinfo(list);
    return rc ? (void *)1 : NULL;
}

static int parallel;
static void check_parallel(const char *name)
{
    pthread_t t[512];
    int failed = 0, n = parallel > 512 ? 512 : parallel;
    double start = now();
    for (int i = 0; i < n; i++)
        if (pthread_create(&t[i], NULL, resolve_one, (void *)(uintptr_t)name))
            n = i;
    for (int i = 0; i < n; i++) {
        void *r;
        pthread_join(t[i], &r);
        failed += r != NULL;
    }
    printf("%-22s %s: %.2f ms for %d threads, %d failed\n", "parallel", name, now() - start, n, failed);
}

static void show_system(void)
{
    static const char *path = "/var/run/mDNSResponder", *conf = "/etc/resolv.conf";
    struct sockaddr_un sun = { .sun_family = AF_UNIX };
    struct sockaddr_in out = { .sin_family = AF_INET, .sin_port = htons(53) };
    socklen_t len = sizeof out;
    struct ifaddrs *list = NULL;
    char text[256];

    strcpy(sun.sun_path, path);
    int s = socket(AF_UNIX, SOCK_STREAM, 0);
    printf("%s: %s\n", path, connect(s, (struct sockaddr *)&sun, sizeof sun) ? strerror(errno) : "accepts connections");
    close(s);

    FILE *f = fopen(conf, "r");
    if (!f)
        printf("%s: %s\n", conf, strerror(errno));
    while (f && fgets(text, sizeof text, f))
        printf("%s: %s", conf, text);
    if (f)
        fclose(f);

    if (!getifaddrs(&list))
        for (struct ifaddrs *i = list; i; i = i->ifa_next)
            if (i->ifa_addr && (i->ifa_addr->sa_family == AF_INET || i->ifa_addr->sa_family == AF_INET6) &&
                !getnameinfo(i->ifa_addr, i->ifa_addr->sa_family == AF_INET ? sizeof(struct sockaddr_in) : sizeof(struct sockaddr_in6),
                             text, sizeof text, NULL, 0, NI_NUMERICHOST))
                printf("%s%s: %s\n", i->ifa_name, i->ifa_flags & IFF_UP ? "" : " (down)", text);

    inet_pton(AF_INET, "1.1.1.1", &out.sin_addr);
    s = socket(AF_INET, SOCK_DGRAM, 0);
    if (connect(s, (struct sockaddr *)&out, sizeof out) || getsockname(s, (struct sockaddr *)&out, &len))
        printf("route to 1.1.1.1: %s\n", strerror(errno));
    else
        printf("route to 1.1.1.1: from %s\n", inet_ntop(AF_INET, &out.sin_addr, text, sizeof text));
    close(s);
}

static int first_answer(const char *name)
{
    static const struct timespec pause = { 0, 5000000 };
    struct addrinfo hints = { .ai_family = AF_INET, .ai_socktype = SOCK_STREAM }, *list = NULL;
    char text[512];
    double end = now() + LIMIT_S * 1e3;

    setvbuf(stdout, NULL, _IONBF, 0);
    puts("started");
    double t = now();
    while (getaddrinfo(name, "80", &hints, &list)) {
        if (now() > end)
            return 1;
        nanosleep(&pause, NULL);
        t = now();
    }
    printf("lookup (%.0f ms)\n", now() - t);
    int n = snprintf(text, sizeof text, "HEAD / HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n", name);
    for (; now() < end; nanosleep(&pause, NULL)) {
        int s = socket(AF_INET, SOCK_STREAM, 0);
        if (s >= 0 && !connect(s, list->ai_addr, list->ai_addrlen)) {
            puts("connected");
            if (write(s, text, (size_t)n) == n && read(s, text, sizeof text) > 12) {
                printf("answer %.12s\n", text);
                return 0;
            }
        }
        close(s);
    }
    return 1;
}

int main(int argc, char **argv)
{
    if (argc == 3 && !strcmp(argv[1], "-t"))
        return first_answer(argv[2]);
    int i = 1;
    if (argc > 3 && !strcmp(argv[1], "-p")) {
        parallel = atoi(argv[2]);
        i = 3;
    }
    if (i >= argc) {
        fprintf(stderr, "usage: lookup [-p COUNT] NAME...\n");
        return 64;
    }
    show_system();
    for (; i < argc; i++) {
        struct in_addr a;
        if (inet_pton(AF_INET, argv[i], &a) == 1) {
            in_child("getnameinfo", check_reverse, argv[i]);
            continue;
        }
        in_child("getaddrinfo", check_getaddrinfo, argv[i]);
        in_child("gethostbyname", check_gethostbyname, argv[i]);
        in_child("res_query", check_res_query, argv[i]);
        in_child("udp", check_udp, argv[i]);
        if (parallel)
            in_child("parallel", check_parallel, argv[i]);
    }
    return 0;
}
