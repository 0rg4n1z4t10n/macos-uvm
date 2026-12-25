#include "bridge.h"
#include "ask.h"
#include <arpa/inet.h>
#include <netinet/in.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

static char vm[256];
static const char *command;
static pthread_mutex_t vm_lock = PTHREAD_MUTEX_INITIALIZER;
static atomic_int number;

typedef struct { int client, guest, number; } way;

static void *from_client(void *arg) {
    way *w = arg;
    char data[1 << 15];
    for (ssize_t n; (n = read(w->client, data, sizeof data)) > 0 && !ask_send(w->guest, data, (unsigned)n);) {}
    shutdown(w->guest, SHUT_RDWR);
    return NULL;
}

/* One connection from the tunnel to an SSH server of its own in the guest, over the agent's channel. */
static void *carry(void *arg) {
    way *w = arg;
    char dir[sizeof vm], kind, *data = malloc(1 << 20);
    pthread_t back;
    pthread_mutex_lock(&vm_lock);
    memcpy(dir, vm, sizeof dir);
    pthread_mutex_unlock(&vm_lock);
    printf("remote: connection %d opens\n", w->number);
    if ((w->guest = ask_open(dir, 3, 7070, command)) >= 0 && !pthread_create(&back, NULL, from_client, w)) {
        for (int n; (n = ask_next(w->guest, &kind, data, 1 << 20)) >= 0 && kind != ASK_EXIT;) {
            if (kind == ASK_STDERR) printf("remote: %.300s", data);
            if (kind != ASK_STDOUT) continue;
            int at = 0;
            for (ssize_t k; at < n && (k = write(w->client, data + at, (size_t)(n - at))) > 0;) at += (int)k;
            if (at < n) break;
        }
        shutdown(w->client, SHUT_RDWR);
        shutdown(w->guest, SHUT_RDWR);
        pthread_join(back, NULL);
    } else {
        printf("remote: the VM didn't answer\n");
    }
    if (w->guest >= 0) close(w->guest);
    close(w->client);
    printf("remote: connection %d is closed\n", w->number);
    free(data);
    free(w);
    return NULL;
}

static void *let_in(void *arg) {
    int listener = (int)(intptr_t)arg;
    for (int c; (c = accept(listener, NULL, NULL)) >= 0;) {
        way *w = calloc(1, sizeof *w);
        pthread_t t;
        w->client = c;
        w->number = atomic_fetch_add(&number, 1) + 1;
        if (!pthread_create(&t, NULL, carry, w)) pthread_detach(t);
    }
    return NULL;
}

void bridge_vm(const char *dir) {
    pthread_mutex_lock(&vm_lock);
    snprintf(vm, sizeof vm, "%s", dir);
    pthread_mutex_unlock(&vm_lock);
}

int bridge_open(const char *request, int *port) {
    struct sockaddr_in a = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    socklen_t n = sizeof a;
    pthread_t t;
    int l = socket(AF_INET, SOCK_STREAM, 0);
    command = request;
    if (bind(l, (struct sockaddr *)&a, sizeof a) || listen(l, 8) || getsockname(l, (struct sockaddr *)&a, &n) || pthread_create(&t, NULL, let_in, (void *)(intptr_t)l)) return close(l), -1;
    *port = ntohs(a.sin_port);
    return l;
}
