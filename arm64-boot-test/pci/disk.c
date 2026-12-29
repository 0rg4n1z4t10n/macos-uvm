#include "pci.h"
#include "quick.h"
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <unistd.h>
#include <xhyve/block_cow.h>
#include <xhyve/pci_emul.h>
#include <xhyve/virtio.h>

#define QUEUE 256
#define SEGMENTS 126
#define THREADS 4
#define SECTOR 512
#define TYPE_BLOCK 2

#define F_SEG_MAX (1ull << 2)
#define F_READ_ONLY (1ull << 5)
#define F_BLOCK_SIZE (1ull << 6)
#define F_FLUSH (1ull << 9)

enum { OP_READ, OP_WRITE, OP_FLUSH = 4, OP_NAME = 8 };
enum { ST_OK, ST_ERROR, ST_UNSUPPORTED };

struct config {
    uint64_t capacity;
    uint32_t size_max, seg_max;
    uint32_t geometry, block_size;
    uint8_t rest[36];
} __packed;

struct request {
    struct request *next;
    struct iovec iov[SEGMENTS + 2];
    int n;
    bool busy;
    uint16_t id;
    uint32_t op;
    uint64_t at, len;
    uint8_t *status;
};

struct disk {
    struct virtio_softc vs;
    struct virtio_consts consts;
    pthread_mutex_t lock;
    pthread_cond_t work, idle;
    struct vqueue_info vq;
    struct config cfg;
    int fd;
    unsigned number;
    bool read_only;
    struct block_cow *writes; /* where the guest's writes go in place of fd, for one thread at a time */
    pthread_mutex_t writing;
    uint64_t size, at_once; /* reads up to this size are answered on the processor that asked */
    int busy;
    struct request *first, **last;
    struct request requests[QUEUE];
};

static ssize_t read_base(void *arg, const struct iovec *iov, int n, off_t at) { return preadv((int)(intptr_t)arg, iov, n, at); }

static ssize_t move(struct disk *d, bool in, const struct iovec *iov, int n, off_t at) {
    if (!d->writes) return in ? preadv(d->fd, iov, n, at) : pwritev(d->fd, iov, n, at);
    pthread_mutex_lock(&d->writing);
    ssize_t got = in ? block_cow_preadv(d->writes, iov, n, at) : block_cow_pwritev(d->writes, iov, n, at);
    pthread_mutex_unlock(&d->writing);
    return got;
}

static bool flush(struct disk *d) {
    if (!d->writes) return d->read_only || !fsync(d->fd);
    pthread_mutex_lock(&d->writing);
    int bad = block_cow_flush(d->writes);
    pthread_mutex_unlock(&d->writing);
    return !bad;
}

static uint8_t transfer(struct disk *d, struct request *r) {
    struct iovec *iov = r->iov + 1;
    int n = r->n - 2;
    if (r->op == OP_FLUSH) return flush(d) ? ST_OK : ST_ERROR;
    if (r->at > d->size || r->len > d->size - r->at || (r->op == OP_WRITE && d->read_only)) return ST_ERROR;
    for (off_t at = (off_t)r->at; n > 0;) {
        ssize_t got = move(d, r->op == OP_READ, iov, n, at);
        if (got < 0 && errno == EINTR) continue;
        if (got <= 0) return ST_ERROR;
        at += got;
        vq_iov_skip(&iov, &n, (size_t)got);
    }
    return ST_OK;
}

static void finish(struct disk *d, struct request *r, uint8_t status) {
    *r->status = status;
    if (vq_ring_ready(&d->vq)) vq_relchain(&d->vq, r->id, r->op == OP_READ ? (uint32_t)r->len + 1 : 1);
}

static void *worker(void *arg) {
    struct disk *d = arg;
    quick_thread();
    pthread_mutex_lock(&d->lock);
    for (;;) {
        struct request *r = d->first;
        if (!r) {
            pthread_cond_wait(&d->work, &d->lock);
            continue;
        }
        if (!(d->first = r->next)) d->last = &d->first;
        pthread_mutex_unlock(&d->lock);
        uint8_t status = transfer(d, r);
        pthread_mutex_lock(&d->lock);
        finish(d, r, status);
        r->busy = false;
        if (!--d->busy) pthread_cond_broadcast(&d->idle);
        if (vq_ring_ready(&d->vq) && vq_endchains_need_intr(&d->vq, 0)) {
            pthread_mutex_unlock(&d->lock);
            vq_interrupt(&d->vs, &d->vq);
            pthread_mutex_lock(&d->lock);
        }
    }
    return NULL;
}

/* False when the driver broke the rules; the queue then stays off until a reset. */
static bool take(struct disk *d) {
    struct iovec iov[SEGMENTS + 2];
    uint16_t id, flags[SEGMENTS + 2];
    struct { uint32_t type, priority; uint64_t sector; } head;
    int n = vq_getchain(&d->vq, &id, iov, SEGMENTS + 2, flags);
    if (n < 2 || n > SEGMENTS + 2 || flags[0] & VRING_DESC_F_WRITE || iov[0].iov_len != sizeof head ||
        !(flags[n - 1] & VRING_DESC_F_WRITE) || iov[n - 1].iov_len < 1) return false;
    struct request *r = &d->requests[id];
    if (r->busy) return false;
    memcpy(&head, iov[0].iov_base, sizeof head);
    memcpy(r->iov, iov, (size_t)n * sizeof *iov);
    r->n = n;
    r->id = id;
    r->op = head.type;
    r->status = iov[n - 1].iov_base;
    r->len = vq_iov_total(iov + 1, n - 2);
    r->at = head.sector > INT64_MAX / SECTOR ? UINT64_MAX : head.sector * SECTOR;
    r->next = NULL;
    for (int i = 1; i < n - 1; i++)
        if (!(flags[i] & VRING_DESC_F_WRITE) != (r->op == OP_WRITE)) return false;
    if (r->op == OP_NAME) {
        char name[20] = {0};
        snprintf(name, sizeof name, "uvm-%u", d->number);
        vq_iov_write(iov + 1, name, min(sizeof name, (size_t)r->len));
        finish(d, r, ST_OK);
    } else if (r->op != OP_READ && r->op != OP_WRITE && r->op != OP_FLUSH) {
        finish(d, r, ST_UNSUPPORTED);
    } else if (r->op == OP_READ && r->len <= d->at_once) {
        finish(d, r, transfer(d, r));
    } else {
        r->busy = true;
        d->busy++;
        *d->last = r;
        d->last = &r->next;
        pthread_cond_signal(&d->work);
    }
    return true;
}

static void notified(void *arg, struct vqueue_info *vq) {
    struct disk *d = arg;
    while (vq_has_descs(vq))
        if (!take(d)) {
            NOTE("disk %u: a request that isn't one, queue off", d->number);
            vq->vq_flags = 0;
            return;
        }
    if (vq_ring_ready(vq) && vq_endchains_need_intr(vq, 0)) pci_interrupt_after(vq);
}

static void reset(void *arg) {
    struct disk *d = arg;
    d->vq.vq_flags = 0;
    while (d->busy) pthread_cond_wait(&d->idle, &d->lock);
    vi_reset_dev(&d->vs);
}

static int config_read(void *arg, int at, int size, uint32_t *v) {
    memcpy(v, (char *)&((struct disk *)arg)->cfg + at, (size_t)size);
    return 0;
}

static void status_changed(UNUSED void *arg, UNUSED uint8_t status) {}

/* The first write to a fresh copy of a large file takes APFS 0.12 s, wherever it goes, and macOS would wait for it about 0.35 s after its start. So the last bytes of the
   file with the guest's writes, which say whose they are and never change, are written once more right away, beside the kernel's start. */
static void *write_first(void *arg) {
    int fd = (int)(intptr_t)arg;
    uint8_t same[32];
    struct stat st;
    if (!fstat(fd, &st) && st.st_size > (off_t)sizeof same && pread(fd, same, sizeof same, st.st_size - (off_t)sizeof same) == sizeof same &&
        pwrite(fd, same, sizeof same, st.st_size - (off_t)sizeof same) != sizeof same) fprintf(stderr, "note the first write to a disk's own file failed: %s\n", strerror(errno));
    close(fd);
    return NULL;
}

static int start(struct pci_devinst *pi, char *options) {
    static unsigned number;
    bool read_only = options[0] == 'r', kept = options[0] == 'k';
    int fd = open(options + 1, read_only || kept ? O_RDONLY : O_RDWR);
    struct stat st;
    if (fd < 0 || fstat(fd, &st) || st.st_size < SECTOR) {
        fprintf(stderr, "error: %s can't be used as a disk: %s\n", options + 1, strerror(errno));
        if (fd >= 0) close(fd);
        return -1;
    }
    struct disk *d = calloc(1, sizeof *d);
    if (!d) return -1;
    const char *at_once = getenv("UVM_DISK_AT_ONCE");
    d->fd = fd;
    d->number = number++;
    d->read_only = read_only;
    d->size = (uint64_t)st.st_size / SECTOR * SECTOR;
    d->at_once = at_once ? strtoull(at_once, NULL, 0) : 64 << 10;
    d->last = &d->first;
    d->cfg = (struct config){.capacity = d->size / SECTOR, .seg_max = SEGMENTS, .block_size = SECTOR};
    d->consts = (struct virtio_consts){.vc_name = "disk", .vc_nvq = 1, .vc_cfgsize = sizeof d->cfg, .vc_reset = reset,
        .vc_cfgread = config_read, .vc_set_status = status_changed,
        .vc_hv_caps = F_SEG_MAX | F_BLOCK_SIZE | F_FLUSH | VIRTIO_RING_F_INDIRECT_DESC | (read_only ? F_READ_ONLY : 0)};
    pthread_mutex_init(&d->lock, NULL);
    pthread_mutex_init(&d->writing, NULL);
    const char *writes = options + strlen(options) + 1;
    if (kept && !(d->writes = block_cow_open(writes, fd, (off_t)d->size, read_base, (void *)(intptr_t)fd))) {
        fprintf(stderr, "error: %s can't keep a disk's writes: %s\n", writes, strerror(errno));
        return -1;
    }
    pthread_cond_init(&d->work, NULL);
    pthread_cond_init(&d->idle, NULL);
    vi_softc_linkup(&d->vs, &d->consts, d, pi, &d->vq);
    d->vs.vs_mtx = &d->lock;
    d->vq.vq_qsize = QUEUE;
    d->vq.vq_notify = notified;
    vi_intr_init(&d->vs, 0, 1);
    pthread_t t;
    int own = kept && !getenv("UVM_FIRST_WRITE") ? open(writes, O_RDWR | O_CLOEXEC) : -1;
    if (own >= 0 && (pthread_create(&t, NULL, write_first, (void *)(intptr_t)own) || pthread_detach(t))) return -1;
    for (int i = 0; i < THREADS; i++)
        if (pthread_create(&t, NULL, worker, d) || pthread_detach(t)) return -1;
    return 0;
}

static int add(char kind_of, const char *path, const char *writes) {
    static const struct pci_devemu kind = {.pe_emu = "disk", .pe_init = start};
    char options[2048];
    if (snprintf(options, sizeof options, "%c%s%c%s", kind_of, path, 0, writes) >= (int)sizeof options) return -1;
    return pci_add(&kind, options, TYPE_BLOCK, 0x018000);
}

int pci_add_disk(const char *path, bool read_only) { return add(read_only ? 'r' : 'w', path, ""); }
int pci_add_kept_disk(const char *path, const char *writes) { return add('k', path, writes); }
