#include "pci.h"
#include "quick.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/uio.h>
#include <sys/un.h>
#include <unistd.h>
#include <xhyve/pci_emul.h>
#include <xhyve/virtio.h>

#define QUEUE 256
#define SEGMENTS 32
#define HEADER 12
#define FRAME_MAX 1522
#define TYPE_NET 1

#define F_MAC (1ull << 5)
#define F_STATUS (1ull << 16)

enum { TO_GUEST, FROM_GUEST };

/* Apple's driver reads more than the two fields it uses, and gets nothing at all from a shorter area. */
struct config { uint8_t mac[6]; uint16_t status; uint8_t unused[56]; } __packed;

struct net {
    struct virtio_softc vs;
    struct virtio_consts consts;
    pthread_mutex_t lock;
    pthread_cond_t room; /* the guest gave buffers, or the queue went away */
    struct vqueue_info vq[2];
    struct config cfg;
    char peer[108], own[108];
    int fd; /* -1 until the switch answers; what the guest sends waits in its queue */
};

static void to_send(void *arg, struct vqueue_info *vq);

static void wait_for_switch(struct net *d) {
    int fd;
    for (int i = 0; (fd = net_connect(d->peer, d->own)) < 0; i++) usleep(i < 5000 ? 1000 : 100000);
    pthread_mutex_lock(&d->lock);
    d->fd = fd;
    if (vq_ring_ready(&d->vq[FROM_GUEST])) to_send(d, &d->vq[FROM_GUEST]);
    pthread_mutex_unlock(&d->lock);
}

/* A frame waits in the socket until the guest has room for it. Before the guest's driver is there it is dropped. */
static void *receive(void *arg) {
    struct net *d = arg;
    quick_thread();
    struct vqueue_info *vq = &d->vq[TO_GUEST];
    uint8_t unwanted[FRAME_MAX];
    if (d->fd < 0) wait_for_switch(d);
    for (;;) {
        struct pollfd p = {.fd = d->fd, .events = POLLIN};
        if (poll(&p, 1, -1) < 0 && errno != EINTR) break;
        pthread_mutex_lock(&d->lock);
        bool interrupt = false;
        for (;;) {
            struct iovec all[SEGMENTS], *iov = all;
            uint16_t id;
            if (!vq_ring_ready(vq)) {
                if (recv(d->fd, unwanted, sizeof unwanted, MSG_DONTWAIT) < 0) break;
                continue;
            }
            if (!vq_has_descs(vq)) {
                vq_kick_enable(vq);
                if (vq_has_descs(vq)) continue;
                if (vq_endchains_need_intr(vq, 0)) { interrupt = true; break; }
                pthread_cond_wait(&d->room, &d->lock);
                continue;
            }
            vq_kick_disable(vq);
            int n = vq_getchain(vq, &id, all, SEGMENTS, NULL);
            if (n < 1 || n > SEGMENTS || vq_iov_total(all, n) <= HEADER) {
                vq->vq_flags = 0;
                break;
            }
            static const uint8_t header[HEADER] = {[10] = 1};
            vq_iov_write(all, header, HEADER);
            vq_iov_skip(&iov, &n, HEADER);
            struct msghdr m = {.msg_iov = iov, .msg_iovlen = n};
            ssize_t got = recvmsg(d->fd, &m, MSG_DONTWAIT);
            if (got <= 0) {
                vq_retchain(vq);
                break;
            }
            vq_relchain(vq, id, (uint32_t)got + HEADER);
        }
        if (vq_ring_ready(vq) && !interrupt) interrupt = vq_endchains_need_intr(vq, 0);
        pthread_mutex_unlock(&d->lock);
        if (interrupt) vq_interrupt(&d->vs, vq);
    }
    return NULL;
}

static void send_frame(struct net *d, struct iovec *iov, int n) {
    struct msghdr m = {.msg_iov = iov, .msg_iovlen = n};
    for (int i = 0; i < 40; i++) {
        if (sendmsg(d->fd, &m, MSG_DONTWAIT) >= 0) return;
        if (errno != ENOBUFS && errno != EAGAIN && errno != EINTR) return;
        usleep(50);
    }
}

static void to_send(void *arg, struct vqueue_info *vq) {
    struct net *d = arg;
    if (d->fd < 0) return;
    while (vq_has_descs(vq)) {
        struct iovec all[SEGMENTS], *iov = all;
        uint16_t id;
        int n = vq_getchain(vq, &id, all, SEGMENTS, NULL);
        if (n < 1 || n > SEGMENTS) {
            vq->vq_flags = 0;
            return;
        }
        vq_iov_skip(&iov, &n, HEADER);
        if (n > 0) send_frame(d, iov, n);
        vq_relchain(vq, id, 0);
    }
    if (vq_ring_ready(vq) && vq_endchains_need_intr(vq, 0)) pci_interrupt_after(vq);
}

static void has_room(void *arg, UNUSED struct vqueue_info *vq) { pthread_cond_signal(&((struct net *)arg)->room); }

static void reset(void *arg) {
    struct net *d = arg;
    vi_reset_dev(&d->vs);
    pthread_cond_signal(&d->room);
}

static int config_read(void *arg, int at, int size, uint32_t *v) {
    memcpy(v, (char *)&((struct net *)arg)->cfg + at, (size_t)size);
    return 0;
}

static void status_changed(UNUSED void *arg, UNUSED uint8_t status) {}

struct options { int fd; uint8_t mac[6]; const char *peer, *own; };

static int start(struct pci_devinst *pi, char *options) {
    const struct options *o = (void *)options;
    struct net *d = calloc(1, sizeof *d);
    if (!d) return -1;
    d->fd = o->fd;
    if (o->peer) snprintf(d->peer, sizeof d->peer, "%s", o->peer), snprintf(d->own, sizeof d->own, "%s", o->own);
    memcpy(d->cfg.mac, o->mac, 6);
    d->cfg.status = 1;
    d->consts = (struct virtio_consts){.vc_name = "net", .vc_nvq = 2, .vc_cfgsize = sizeof d->cfg, .vc_reset = reset,
        .vc_cfgread = config_read, .vc_set_status = status_changed, .vc_hv_caps = F_MAC | F_STATUS};
    pthread_mutex_init(&d->lock, NULL);
    pthread_cond_init(&d->room, NULL);
    vi_softc_linkup(&d->vs, &d->consts, d, pi, d->vq);
    d->vs.vs_mtx = &d->lock;
    d->vq[TO_GUEST].vq_qsize = d->vq[FROM_GUEST].vq_qsize = QUEUE;
    d->vq[TO_GUEST].vq_notify = has_room;
    d->vq[FROM_GUEST].vq_notify = to_send;
    vi_intr_init(&d->vs, 0, 1);
    pthread_t t;
    return pthread_create(&t, NULL, receive, d) || pthread_detach(t) ? -1 : 0;
}

static int add(struct options o, const uint8_t mac[6]) {
    static const struct pci_devemu kind = {.pe_emu = "net", .pe_init = start};
    memcpy(o.mac, mac, 6);
    return pci_add(&kind, (char *)&o, TYPE_NET, 0x020000);
}

int pci_add_net(int fd, const uint8_t mac[6]) { return add((struct options){.fd = fd}, mac); }

int pci_add_net_at(const char *peer, const char *own, const uint8_t mac[6]) {
    struct sockaddr_un a;
    if (strlen(peer) >= sizeof a.sun_path || strlen(own) >= sizeof a.sun_path) return -1;
    return add((struct options){.fd = -1, .peer = peer, .own = own}, mac);
}

int net_connect(const char *peer, const char *own) {
    struct sockaddr_un a = {.sun_family = AF_UNIX}, b = {.sun_family = AF_UNIX};
    int fd = socket(AF_UNIX, SOCK_DGRAM, 0), out = 1 << 20, in = 4 << 20;
    if (fd < 0 || strlen(peer) >= sizeof a.sun_path || strlen(own) >= sizeof b.sun_path) return -1;
    strcpy(a.sun_path, peer);
    strcpy(b.sun_path, own);
    unlink(own);
    setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &out, sizeof out);
    setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &in, sizeof in);
    if (bind(fd, (void *)&b, sizeof b) || connect(fd, (void *)&a, sizeof a) || send(fd, "VFKT", 4, 0) != 4) {
        close(fd);
        return -1;
    }
    return fd;
}
