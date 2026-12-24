#include "ask.h"
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

enum { REQUEST = 1, STDOUT = 4, STDERR = 5, EXIT = 6, ERROR = 8 };

static int64_t ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000ll + t.tv_nsec / 1000000;
}

static int address(struct sockaddr_un *a, const char *dir, const char *name) {
    memset(a, 0, sizeof *a);
    a->sun_family = AF_UNIX;
    return snprintf(a->sun_path, sizeof a->sun_path, "%s/%s", dir, name) < (int)sizeof a->sun_path ? 0 : -1;
}

static int readable(int fd, int64_t end) {
    struct pollfd p = {.fd = fd, .events = POLLIN};
    int64_t left = end - ms();
    return poll(&p, 1, left > 0 ? (int)left : 0) == 1;
}

static int take(int fd, void *to, size_t n, int64_t end) {
    for (size_t got = 0; got < n;) {
        if (!readable(fd, end)) return -1;
        ssize_t r = read(fd, (char *)to + got, n - got);
        if (r <= 0) return -1;
        got += (size_t)r;
    }
    return 0;
}

int ask_listen(const char *dir, unsigned port) {
    char name[32];
    struct sockaddr_un a;
    snprintf(name, sizeof name, "%08x.%08x", 2, port);
    if (address(&a, dir, name)) return -1;
    unlink(a.sun_path);
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd >= 0 && (bind(fd, (struct sockaddr *)&a, sizeof a) || listen(fd, 4))) close(fd), fd = -1;
    return fd;
}

int ask_ready(int listener, int wait_ms) {
    if (!readable(listener, ms() + wait_ms)) return -1;
    int c = accept(listener, NULL, NULL);
    if (c < 0) return -1;
    close(c);
    return 0;
}

int ask_run(const char *dir, unsigned cid, unsigned port, const char *json, char *out, unsigned size, int wait_ms) {
    int64_t end = ms() + wait_ms;
    struct sockaddr_un a;
    char hello[32];
    size_t len = strlen(json);
    uint8_t head[5] = {REQUEST, len >> 24 & 255, len >> 16 & 255, len >> 8 & 255, len & 255};
    unsigned used = 0;
    int status = -1, fd = socket(AF_UNIX, SOCK_STREAM, 0);
    out[0] = 0;
    if (fd < 0 || address(&a, dir, "connect") || connect(fd, (struct sockaddr *)&a, sizeof a)) goto done;
    snprintf(hello, sizeof hello, "%08x.%08x\n", cid, port);
    if (write(fd, hello, 18) != 18 || write(fd, head, 5) != 5 || write(fd, json, len) != (ssize_t)len) goto done;
    while (!take(fd, head, 5, end)) {
        uint32_t n = (uint32_t)head[1] << 24 | (uint32_t)head[2] << 16 | (uint32_t)head[3] << 8 | head[4];
        char *data = n < 1 << 20 ? malloc(n + 1) : NULL;
        if (!data || take(fd, data, n, end)) {
            free(data);
            break;
        }
        data[n] = 0;
        if (head[0] == STDOUT || head[0] == STDERR || head[0] == ERROR) {
            uint32_t k = n < size - 1 - used ? n : size - 1 - used;
            memcpy(out + used, data, k);
            out[used += k] = 0;
        }
        const char *s = head[0] == EXIT ? strstr(data, "\"status\"") : NULL;
        if (s && (s = strchr(s, ':'))) status = atoi(s + 1);
        free(data);
        if (head[0] == EXIT) break;
    }
done:
    if (fd >= 0) close(fd);
    return status;
}
