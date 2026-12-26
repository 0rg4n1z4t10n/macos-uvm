#include "include/CUVMShims.h"

#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#define BLOCK (256 * 1024)
#define CHECK_MS 1000 /* how often a side that waits looks whether the tunnel is still there */

#ifdef MSG_NOSIGNAL
#define QUIET MSG_NOSIGNAL
#else
#define QUIET 0
#endif

static void no_sigpipe(int fd) {
#ifdef SO_NOSIGPIPE
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#else
    (void)fd;
#endif
}

int uvm_tcp_open(const char *address, uint16_t port, int backlog) {
    struct addrinfo hints = { .ai_flags = AI_NUMERICHOST | AI_NUMERICSERV, .ai_socktype = SOCK_STREAM }, *a;
    char service[8];
    int one = 1;
    snprintf(service, sizeof(service), "%u", port);
    if (getaddrinfo(address, service, &hints, &a) != 0) {
        errno = EINVAL;
        return -1;
    }
    int fd = socket(a->ai_family, SOCK_STREAM, 0), failed = fd < 0;
    if (!failed) fcntl(fd, F_SETFD, FD_CLOEXEC);
    if (!failed && backlog > 0) {
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
        if (a->ai_family == AF_INET6) setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &one, sizeof(one));
        failed = bind(fd, a->ai_addr, a->ai_addrlen) != 0 || listen(fd, backlog) != 0;
    } else if (!failed) {
        failed = connect(fd, a->ai_addr, a->ai_addrlen) != 0;
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    }
    int saved = errno;
    freeaddrinfo(a);
    if (failed && fd >= 0) close(fd);
    errno = saved;
    return failed ? -1 : fd;
}

uint16_t uvm_tcp_port(int fd) {
    struct sockaddr_storage a;
    socklen_t n = sizeof(a);
    if (getsockname(fd, (struct sockaddr *)&a, &n) != 0) return 0;
    return ntohs(a.ss_family == AF_INET6 ? ((struct sockaddr_in6 *)&a)->sin6_port : ((struct sockaddr_in *)&a)->sin_port);
}

void uvm_tcp_reset(int fd) {
    struct linger none = { 1, 0 };
    setsockopt(fd, SOL_SOCKET, SO_LINGER, &none, sizeof(none));
    close(fd);
}

struct relay {
    int tcp, tunnel;
    pthread_mutex_t lock;
    pthread_cond_t cond;
    bool done;   /* the TCP side has ended, and the tunnel's sending side is shut */
    bool broken; /* not in an orderly way */
};

static bool is_broken(struct relay *r) {
    pthread_mutex_lock(&r->lock);
    bool broken = r->broken;
    pthread_mutex_unlock(&r->lock);
    return broken;
}

/* The far end has closed the tunnel, not just its sending side. Says nothing once the sending side is shut here. */
static bool tunnel_gone(struct relay *r) {
    struct pollfd p = { .fd = r->tunnel, .events = POLLOUT };
    pthread_mutex_lock(&r->lock);
    bool gone = r->broken || (!r->done && poll(&p, 1, 0) == 1 && (p.revents & (POLLHUP | POLLERR | POLLNVAL)));
    pthread_mutex_unlock(&r->lock);
    return gone;
}

static void *from_tcp(void *arg) {
    struct relay *r = arg;
    char *block = malloc(BLOCK);
    bool broken = block == NULL;
    while (!broken) {
        ssize_t n = recv(r->tcp, block, BLOCK, 0);
        if (n < 0 && errno == EINTR) continue;
        if (n == 0) break;
        broken = n < 0;
        for (ssize_t at = 0; !broken && at < n;) {
            ssize_t sent = send(r->tunnel, block + at, (size_t)(n - at), QUIET);
            if (sent > 0) at += sent;
            else broken = errno != EINTR;
        }
    }
    free(block);
    pthread_mutex_lock(&r->lock);
    r->done = true;
    r->broken |= broken;
    shutdown(r->tunnel, broken ? SHUT_RDWR : SHUT_WR);
    pthread_cond_signal(&r->cond);
    pthread_mutex_unlock(&r->lock);
    return NULL;
}

enum end { ENDED, REFUSED, GONE };

/* The TCP side is written to without blocking, as only closing it would wake a thread that blocks there. */
static enum end to_tcp(struct relay *r, const char *data, size_t n) {
    while (n > 0) {
        struct pollfd p = { .fd = r->tcp, .events = POLLOUT };
        ssize_t sent = send(r->tcp, data, n, QUIET | MSG_DONTWAIT);
        if (sent > 0) {
            data += sent;
            n -= (size_t)sent;
        } else if (errno != EINTR && errno != EAGAIN && errno != EWOULDBLOCK) {
            return REFUSED;
        } else if (poll(&p, 1, CHECK_MS) == 0 && tunnel_gone(r)) {
            return GONE;
        }
    }
    return ENDED;
}

static enum end from_tunnel(struct relay *r, const void *first, size_t length) {
    char *block = malloc(BLOCK);
    enum end end = block ? to_tcp(r, first, length) : GONE;
    while (end == ENDED) {
        ssize_t n = recv(r->tunnel, block, BLOCK, 0);
        if (n < 0 && errno == EINTR) continue;
        if (n < 0) end = GONE;
        if (n <= 0) break;
        end = to_tcp(r, block, (size_t)n);
    }
    free(block);
    return end == ENDED && is_broken(r) ? GONE : end;
}

static enum end wait_for_tcp(struct relay *r) {
    for (bool done = false; !done;) {
        struct timespec until;
        clock_gettime(CLOCK_REALTIME, &until);
        until.tv_sec += CHECK_MS / 1000;
        pthread_mutex_lock(&r->lock);
        if (!r->done) pthread_cond_timedwait(&r->cond, &r->lock, &until);
        done = r->done;
        pthread_mutex_unlock(&r->lock);
        if (!done && tunnel_gone(r)) return GONE;
    }
    return is_broken(r) ? GONE : ENDED;
}

int uvm_relay(int tcp, int tunnel, const void *first, size_t length, unsigned linger_ms) {
    struct relay r = { .tcp = tcp, .tunnel = tunnel, .lock = PTHREAD_MUTEX_INITIALIZER, .cond = PTHREAD_COND_INITIALIZER };
    pthread_t back;
    int one = 1;
    no_sigpipe(tcp);
    no_sigpipe(tunnel);
    setsockopt(tcp, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    if (pthread_create(&back, NULL, from_tcp, &r) != 0) {
        uvm_tcp_reset(tcp);
        close(tunnel);
        return -1;
    }
    enum end end = from_tunnel(&r, first, length);
    if (end == ENDED) {
        shutdown(tcp, SHUT_WR);
        end = wait_for_tcp(&r);
    }
    if (end == GONE) {
        pthread_mutex_lock(&r.lock);
        r.broken = true;
        pthread_mutex_unlock(&r.lock);
        shutdown(tunnel, SHUT_RDWR);
        /* Only wakes the thread: ending the other side would look like an orderly end. */
        shutdown(tcp, SHUT_RD);
    }
    pthread_join(back, NULL);
    if (end == REFUSED && !is_broken(&r)) {
        /* What the server said before it stopped listening gets lost if the tunnel closes with data nobody read. */
        struct pollfd p = { .fd = tunnel, .events = POLLIN };
        char rest[4096];
        struct timespec now, until;
        clock_gettime(CLOCK_MONOTONIC, &until);
        until.tv_sec += CHECK_MS / 1000;
        do clock_gettime(CLOCK_MONOTONIC, &now);
        while ((now.tv_sec < until.tv_sec || (now.tv_sec == until.tv_sec && now.tv_nsec < until.tv_nsec)) &&
               poll(&p, 1, CHECK_MS) == 1 && recv(tunnel, rest, sizeof(rest), 0) > 0);
    }
    if (end == ENDED) close(tcp);
    else uvm_tcp_reset(tcp);
    if (end == ENDED) usleep(linger_ms * 1000);
    close(tunnel);
    return end == ENDED ? 0 : -1;
}
