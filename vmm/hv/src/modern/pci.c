#include "pci.h"
#include <signal.h>
#include <stdarg.h>
#include <stddef.h>
#include <xhyve/pci_emul.h>
#include <xhyve/virtio.h>

#define FUNCTIONS 16
#define VECTORS 4
#define FRAME_SIZE 0x10000
#define FRAME_TYPER 0x008
#define FRAME_SETSPI 0x040
#define FRAME_IIDR 0xfcc

#define BAR_SIZE 0x8000u
#define BAR_TABLE 0x4000u
#define BAR_PENDING 0x5000u

#define CMD_MEMORY 2
#define CMD_NO_LINE 0x400
#define STATUS_LINE 8
#define CMD_WRITABLE 0x0546
#define MSIX_ENABLE 0x8000
#define MSIX_MASK_ALL 0x4000

extern const struct pci_devemu *const pci_de_vsock_set;

typedef struct { uint64_t address; uint32_t data, masked; } msix_entry;
typedef struct { unsigned n; uint32_t intid[2 * VECTORS]; } irq_list;

/* One device, in the slot after its place in the list. What follows vs is protected by its vs_mtx, like the registers in virtio.c;
 * threads read per_queue without it. */
struct function {
    struct pci_devinst pi;
    struct virtio_softc *vs;
    msix_entry table[VECTORS];
    uint32_t pending;
    unsigned cap_msi, cap_msix, cap_window;
    uint32_t after; /* queues to interrupt for once the lock is free */
    bool msi_was_on, per_queue, line_up;
    uint8_t *link;
};

static pci_config C;
static struct function devices[FUNCTIONS];
static unsigned ndevices, msi_messages, msix_vectors;
static bool bridge;
int pci_log_level;

static struct function *of(struct pci_devinst *pi) { return (struct function *)((char *)pi - offsetof(struct function, pi)); }

void pci_note(const char *fmt, ...) {
    char line[256];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(line, sizeof line, fmt, ap);
    va_end(ap);
    fprintf(stderr, "pci: %s\n", line);
}

static const char *const common_names[VI_COMMON_SIZE] = {
    [0] = "device_feature_select", [4] = "device_feature", [8] = "driver_feature_select", [12] = "driver_feature",
    [16] = "config_msix_vector", [18] = "num_queues", [20] = "device_status", [21] = "config_generation",
    [22] = "queue_select", [24] = "queue_size", [26] = "queue_msix_vector", [28] = "queue_enable",
    [30] = "queue_notify_off", [32] = "queue_desc", [36] = "queue_desc+4", [40] = "queue_driver",
    [44] = "queue_driver+4", [48] = "queue_device", [52] = "queue_device+4"};

/* The page picks the bitmap: absent functions, our configuration space, the MSI frame, the BAR. */
enum { SEEN_ABSENT, SEEN_CONFIG = 16, SEEN_FRAME, SEEN_BAR, SEEN_PAGES = SEEN_BAR + 8 };

static void trace(const struct function *f, const char *where, unsigned page, uint32_t at, unsigned size, bool write, uint64_t v) {
    static uint8_t bits[FUNCTIONS][2][SEEN_PAGES * 0x1000 / 8];
    if (!pci_log_level) return;
    uint8_t (*seen)[SEEN_PAGES * 0x1000 / 8] = bits[f ? f - devices : 0];
    unsigned slot = f ? (unsigned)(f - devices) + 1 : 0;
    uint32_t bit = page * 0x1000 + at;
    const char *name = page == SEEN_BAR && at < VI_COMMON_SIZE && common_names[at] ? common_names[at] : "";
    if (page == SEEN_BAR && at >= 24 && at < VI_COMMON_SIZE) bit += 64u * (1 + ((unsigned)f->vs->vs_curq & 7));
    uint8_t old = __atomic_fetch_or(&seen[write][bit / 8], (uint8_t)(1 << bit % 8), __ATOMIC_RELAXED);
    if (pci_log_level > 1 || !(old >> bit % 8 & 1))
        pci_note("%u: %s %s+%#x size %u %s %#llx %s", slot, write ? "write" : "read", where,
                 page > SEEN_BAR ? (page - SEEN_BAR) * 0x1000 + at : at, size, write ? "<-" : "=", (unsigned long long)v, name);
}

static uint64_t ones(unsigned size) { return size >= 8 ? ~0ull : (1ull << size * 8) - 1; }

/* Asks for the last byte too, so that a callback whose range check wraps can't let a guest out of its memory. */
void *paddr_guest2host(uint64_t pa, size_t len) {
    uint64_t last = len ? len - 1 : 0;
    if (pa > UINT64_MAX - last) return NULL;
    uint8_t *p = C.ram(C.ctx, pa, last + 1);
    if (!p || !last) return p;
    return C.ram(C.ctx, pa + last, 1) == p + last ? p : NULL;
}

/* Interrupts */

static bool frame_intid(uint32_t data, uint32_t *id) {
    *id = data & 0x3ff;
    return *id - 32 - C.msi_base_spi < C.msi_spis;
}

static void send_all(const irq_list *l) {
    for (unsigned i = 0; i < l->n; i++) C.interrupt(C.ctx, l->intid[i]);
}

static void message(irq_list *l, uint64_t address, uint32_t data) {
    static uint32_t told[32];
    uint32_t id, bit;
    if (address != C.msi_frame + FRAME_SETSPI || !frame_intid(data, &id)) {
        NOTE("message %#x to %#llx is not for the MSI frame, dropped", data, (unsigned long long)address);
        return;
    }
    bit = 1u << id % 32;
    if (!(told[id / 32] & bit)) NOTE("first interrupt %u", id);
    told[id / 32] |= bit;
    l->intid[l->n++] = id;
}

static bool msix_on(struct function *f) { return f->cap_msix && pci_get_cfgdata16(&f->pi, (int)f->cap_msix + 2) & MSIX_ENABLE; }
static bool msi_on(struct function *f) { return f->cap_msi && !msix_on(f) && f->pi.cfg[f->cap_msi + 2] & 1; }

static unsigned msi_granted(struct function *f) {
    unsigned n = 1u << (f->pi.cfg[f->cap_msi + 2] >> 4 & 7);
    return min(n, msi_messages);
}

static void message_msi(struct function *f, irq_list *l, unsigned vector) {
    unsigned n = msi_granted(f);
    uint32_t data = pci_get_cfgdata16(&f->pi, (int)f->cap_msi + 12);
    uint64_t address = pci_get_cfgdata32(&f->pi, (int)f->cap_msi + 4) | (uint64_t)pci_get_cfgdata32(&f->pi, (int)f->cap_msi + 8) << 32;
    message(l, address, (data & ~(n - 1)) | (vector < n ? vector : 0));
}

static void deliver_pending(struct function *f, irq_list *l) {
    if (!msix_on(f) || pci_get_cfgdata16(&f->pi, (int)f->cap_msix + 2) & MSIX_MASK_ALL) return;
    for (unsigned v = 0; v < msix_vectors; v++) {
        if (!(f->pending >> v & 1) || f->table[v].masked) continue;
        f->pending &= ~(1u << v);
        message(l, f->table[v].address, f->table[v].data);
    }
}

static void set_line(struct function *f) {
    bool up = f->vs->vs_isr && !msix_on(f) && !msi_on(f);
    if (!C.line) return;
    f->pi.cfg[6] = (uint8_t)((f->pi.cfg[6] & ~STATUS_LINE) | (up ? STATUS_LINE : 0));
    up = up && !(pci_get_cfgdata16(&f->pi, 4) & CMD_NO_LINE);
    if (up != f->line_up) C.line(C.ctx, C.line_base + f->pi.pi_slot, up);
    f->line_up = up;
}

void vq_interrupt(struct virtio_softc *vs, struct vqueue_info *vq) {
    struct function *f = of(vs->vs_pi);
    irq_list l = {0};
    pthread_mutex_lock(vs->vs_mtx);
    if (vq_ring_ready(vq)) {
        vs->vs_isr |= VTCFG_ISR_QUEUES;
        if (msi_on(f)) {
            message_msi(f, &l, vq->vq_msix_idx);
        } else if (vq->vq_msix_idx < pci_intr_vectors(&f->pi)) {
            f->pending |= 1u << vq->vq_msix_idx;
            deliver_pending(f, &l);
        }
        set_line(f);
    }
    pthread_mutex_unlock(vs->vs_mtx);
    send_all(&l);
}

void pci_interrupt_after(struct vqueue_info *vq) { of(vq->vq_vs->vs_pi)->after |= 1u << vq->vq_num; }

int pci_intr_per_queue(struct pci_devinst *pi) { return __atomic_load_n(&of(pi)->per_queue, __ATOMIC_RELAXED); }

unsigned pci_intr_vectors(UNUSED struct pci_devinst *pi) { return msix_vectors ? msix_vectors : msi_messages; }

/* The guest may switch MSI or MSI-X off to mask it, so what came meanwhile is sent once it is on. */
static void interrupts_changed(struct function *f, irq_list *l) {
    bool msi = msi_on(f);
    __atomic_store_n(&f->per_queue, !msi || msi_granted(f) > 1, __ATOMIC_RELAXED);
    if (msi && !f->msi_was_on) {
        if (f->vs->vs_isr && (!f->pending || msi_granted(f) == 1)) f->pending = 1;
        for (unsigned v = 0; f->vs->vs_isr && v < VECTORS; v++)
            if (f->pending >> v & 1) message_msi(f, l, v);
        f->pending = 0;
    }
    f->msi_was_on = msi;
    deliver_pending(f, l);
    set_line(f);
}

/* BAR 0 */

static uint64_t bar_access(struct function *f, uint32_t at, unsigned size, bool write, uint64_t v, irq_list *l) {
    uint32_t in_page = at & 0xfff;
    if (at >= BAR_SIZE || in_page + size > 0x1000) return ones(size);
    if (at < VI_BAR_SIZE) {
        if (write) vi_pci_write(0, &f->pi, 0, at, (int)size, v);
        else v = vi_pci_read(0, &f->pi, 0, at, (int)size);
        if (!f->vs->vs_status) f->pending = 0;
        return v;
    }
    if (at - in_page == BAR_TABLE && in_page + size <= msix_vectors * sizeof f->table[0]) {
        if (!write) {
            v = 0;
            memcpy(&v, (char *)f->table + in_page, size);
            return v;
        }
        memcpy((char *)f->table + in_page, &v, size);
        f->table[in_page / sizeof f->table[0]].address &= ~3ull;
        f->table[in_page / sizeof f->table[0]].masked &= 1;
        interrupts_changed(f, l);
        return v;
    }
    if (at == BAR_PENDING && !write) return f->pending;
    return 0;
}

/* Configuration space */

static uint32_t put_capability(struct function *f, uint32_t at, uint8_t id, uint8_t len) {
    *f->link = (uint8_t)at;
    f->link = &f->pi.cfg[at + 1];
    f->pi.cfg[at] = id;
    f->pi.cfg[at + 2] = len;
    return at + ((len + 3u) & ~3u);
}

static uint32_t put_virtio(struct function *f, uint32_t at, uint8_t type, uint8_t len, uint32_t offset, uint32_t length) {
    f->pi.cfg[at + 3] = type;
    pci_set_cfgdata32(&f->pi, (int)at + 8, offset);
    pci_set_cfgdata32(&f->pi, (int)at + 12, length);
    return put_capability(f, at, 9, len);
}

static uint32_t env(const char *name, uint32_t otherwise) {
    const char *s = getenv(name);
    return s && *s ? (uint32_t)strtoul(s, NULL, 0) : otherwise;
}

/* The environment changes only the socket's numbers. */
static void build_config(struct function *f, uint16_t type, uint32_t class, bool changeable) {
#define NUMBER(name, otherwise) (changeable ? env("UVM_PCI_" name, otherwise) : (otherwise))
    memset(f->pi.cfg, 0, sizeof f->pi.cfg);
    f->link = &f->pi.cfg[0x34];
    pci_set_cfgdata16(&f->pi, 0x00, (uint16_t)NUMBER("VENDOR", VIRTIO_VENDOR));
    pci_set_cfgdata16(&f->pi, 0x02, (uint16_t)NUMBER("DEVICE", 0x1040u + type));
    pci_set_cfgdata16(&f->pi, 0x06, 0x0010);
    pci_set_cfgdata32(&f->pi, 0x08, NUMBER("CLASS", class) << 8 | (NUMBER("REVISION", 1) & 0xff));
    pci_set_cfgdata16(&f->pi, 0x2c, (uint16_t)NUMBER("SUBVENDOR", VIRTIO_VENDOR));
    pci_set_cfgdata16(&f->pi, 0x2e, (uint16_t)NUMBER("SUBDEVICE", 0x1100));
    memcpy(f->pi.writable + 0x04, &(uint16_t){CMD_WRITABLE}, 2);
    f->pi.writable[0x0c] = f->pi.writable[0x3c] = 0xff;
    f->pi.cfg[0x3d] = C.line != NULL;
    memcpy(f->pi.writable + 0x10, &(uint32_t){~(BAR_SIZE - 1)}, 4);

    uint32_t at = 0x40;
    if (msi_messages) {
        f->cap_msi = at;
        at = put_capability(f, at, 5, 16);
        pci_set_cfgdata16(&f->pi, (int)f->cap_msi + 2, (uint16_t)(0x80 | (msi_messages / 2) << 1));
        f->pi.writable[f->cap_msi + 2] = 0x71;
        memset(f->pi.writable + f->cap_msi + 4, 0xff, 10);
        f->pi.writable[f->cap_msi + 4] = 0xfc;
    }
    if (msix_vectors) {
        f->cap_msix = at;
        at = put_capability(f, at, 0x11, 12);
        pci_set_cfgdata16(&f->pi, (int)f->cap_msix + 2, (uint16_t)(msix_vectors - 1));
        pci_set_cfgdata32(&f->pi, (int)f->cap_msix + 4, BAR_TABLE);
        pci_set_cfgdata32(&f->pi, (int)f->cap_msix + 8, BAR_PENDING);
        f->pi.writable[f->cap_msix + 3] = 0xc0;
    }
    at = put_virtio(f, at, 1, 16, VI_BAR_COMMON, VI_COMMON_SIZE);
    pci_set_cfgdata32(&f->pi, (int)at + 16, VI_NOTIFY_MULTIPLIER);
    at = put_virtio(f, at, 2, 20, VI_BAR_NOTIFY, 0x1000);
    at = put_virtio(f, at, 3, 16, VI_BAR_ISR, 1);
    at = put_virtio(f, at, 4, 16, VI_BAR_DEVICE, (uint32_t)f->vs->vs_vc->vc_cfgsize);
    f->cap_window = at;
    put_virtio(f, at, 5, 20, 0, 0);
    f->pi.writable[f->cap_window + 4] = 0xff;
    memset(f->pi.writable + f->cap_window + 8, 0xff, 12);
}

/* The virtio capability that reaches the BAR through configuration space. */
static void window_access(struct function *f, bool write, irq_list *l) {
    uint32_t at = pci_get_cfgdata32(&f->pi, (int)f->cap_window + 8), size = pci_get_cfgdata32(&f->pi, (int)f->cap_window + 12);
    uint32_t data = pci_get_cfgdata32(&f->pi, (int)f->cap_window + 16);
    if (f->pi.cfg[f->cap_window + 4] || (size != 1 && size != 2 && size != 4) || at % size) return;
    uint64_t v = bar_access(f, at, size, write, data & ones(size), l);
    if (!write) pci_set_cfgdata32(&f->pi, (int)f->cap_window + 16, (uint32_t)v);
}

static uint64_t config_access(struct function *f, uint32_t at, unsigned size, bool write, uint64_t v, irq_list *l) {
    bool window = at < f->cap_window + 20 && at + size > f->cap_window + 16;
    if (!write) {
        if (window) window_access(f, false, l);
        v = 0;
        if (at < sizeof f->pi.cfg) memcpy(&v, f->pi.cfg + at, min(size, sizeof f->pi.cfg - at));
        return v;
    }
    uint32_t bar = pci_get_cfgdata32(&f->pi, 0x10), command = f->pi.cfg[4];
    for (unsigned i = 0; i < size && at + i < sizeof f->pi.cfg; i++) {
        uint8_t mask = f->pi.writable[at + i], byte = (uint8_t)(v >> 8 * i);
        f->pi.cfg[at + i] = (uint8_t)((f->pi.cfg[at + i] & ~mask) | (byte & mask));
    }
    if (bar != pci_get_cfgdata32(&f->pi, 0x10) || command != f->pi.cfg[4])
        NOTE("%d: command %#x, BAR 0 at %#x", f->pi.pi_slot, f->pi.cfg[4], pci_get_cfgdata32(&f->pi, 0x10));
    if (window) window_access(f, true, l);
    interrupts_changed(f, l);
    return v;
}

static uint64_t bridge_read(uint32_t at, unsigned size) {
    static const uint32_t header[16] = {0x00081b36, 0, 0x06000000};
    uint64_t v = 0;
    if (at < sizeof header) memcpy(&v, (const char *)header + at, min(size, sizeof header - at));
    return v;
}

static uint64_t ecam_access(uint64_t offset, unsigned size, bool write, uint64_t v) {
    uint32_t at = offset & 0xfff;
    uint64_t function = offset >> 12;
    irq_list l = {0};
    if (at + size > 0x1000) return ones(size);
    if (function == 0 && bridge) return write ? v : bridge_read(at, size);
    unsigned n = __atomic_load_n(&ndevices, __ATOMIC_ACQUIRE);
    if (function & 7 || !function || function >> 3 > n) {
        if (function < 256) trace(NULL, "absent function", SEEN_ABSENT, (uint32_t)function, size, write, write ? v : ones(size));
        return ones(size);
    }
    struct function *f = &devices[(function >> 3) - 1];
    pthread_mutex_lock(f->vs->vs_mtx);
    v = config_access(f, at, size, write, v, &l);
    trace(f, "config", SEEN_CONFIG, at, size, write, v);
    pthread_mutex_unlock(f->vs->vs_mtx);
    send_all(&l);
    return v;
}

static uint64_t memory_access(uint64_t pa, unsigned size, bool write, uint64_t v) {
    unsigned n = __atomic_load_n(&ndevices, __ATOMIC_ACQUIRE);
    for (struct function *f = devices; f < devices + n; f++) {
        irq_list l = {0};
        pthread_mutex_lock(f->vs->vs_mtx);
        uint64_t at = pa - pci_get_cfgdata32(&f->pi, 0x10);
        bool ours = at < BAR_SIZE && f->pi.cfg[4] & CMD_MEMORY;
        if (ours) {
            if (write) trace(f, "BAR", SEEN_BAR + (unsigned)(at >> 12), at & 0xfff, size, write, v);
            v = bar_access(f, (uint32_t)at, size, write, v, &l);
            set_line(f);
            if (!write) trace(f, "BAR", SEEN_BAR + (unsigned)(at >> 12), at & 0xfff, size, write, v);
        }
        uint32_t after = f->after;
        f->after = 0;
        pthread_mutex_unlock(f->vs->vs_mtx);
        send_all(&l);
        for (; after; after &= after - 1) vq_interrupt(f->vs, &f->vs->vs_queues[__builtin_ctz(after)]);
        if (ours) return v;
    }
    return ones(size);
}

static uint32_t frame_register(uint32_t at) {
    if (at == FRAME_TYPER) return 1u << 31 | (C.msi_base_spi + 32) << 16 | C.msi_spis;
    if (at == FRAME_IIDR) return 0x43b;
    return 0;
}

static uint64_t frame_access(uint32_t at, unsigned size, bool write, uint64_t v) {
    uint32_t id;
    if (!write) {
        uint32_t word = at & ~3u;
        v = (frame_register(word) | (uint64_t)frame_register(word + 4) << 32) >> 8 * (at & 3);
    } else if (at == FRAME_SETSPI && size >= 2 && frame_intid((uint32_t)v, &id)) {
        C.interrupt(C.ctx, id);
    }
    if (at < 0x1000) trace(NULL, "MSI frame", SEEN_FRAME, at, size, write, v & ones(size));
    return v;
}

bool pci_access(uint64_t pa, unsigned size, bool write, uint64_t *value) {
    if (!__atomic_load_n(&ndevices, __ATOMIC_ACQUIRE)) return false;
    bool known = size == 1 || size == 2 || size == 4 || size == 8;
    uint64_t v = write ? *value & ones(size) : 0, r = ~0ull;
    if (pa - C.msi_frame < FRAME_SIZE) {
        if (known) r = frame_access((uint32_t)(pa - C.msi_frame), size, write, v);
    } else if (pa - C.ecam < C.ecam_size) {
        if (known) r = ecam_access(pa - C.ecam, size, write, v);
    } else if (pa - C.mem < C.mem_size) {
        if (known) r = memory_access(pa, size, write, v);
    } else {
        return false;
    }
    if (!write) *value = r & ones(size);
    return true;
}

int pci_add(const struct pci_devemu *kind, char *options, uint16_t type, uint32_t class) {
    if (ndevices == FUNCTIONS) return -1;
    struct function *f = &devices[ndevices];
    f->pi.pi_slot = (uint8_t)(ndevices + 1);
    f->per_queue = true;
    if (kind->pe_init(&f->pi, options)) return -1;
    f->vs = f->pi.pi_arg;
    f->vs->vs_vc->vc_hv_caps |= VIRTIO_F_VERSION_1 | (env("UVM_PCI_INDIRECT", 0) ? VIRTIO_RING_F_INDIRECT_DESC : 0);
    build_config(f, type, class, kind == pci_de_vsock_set);
    for (int i = 0; i < VECTORS; i++) f->table[i].masked = 1;
    __atomic_store_n(&ndevices, ndevices + 1, __ATOMIC_RELEASE);
    return 0;
}

int pci_start(const pci_config *c, uint32_t guest_cid, const char *vsock_dir) {
    char options[256];
    struct sigaction pipe_action;
    if (ndevices || !c->ram || !c->interrupt || strchr(vsock_dir, ',')) return -1;
    if (c->mem + c->mem_size > 1ull << 32 || c->mem_size < BAR_SIZE || c->msi_base_spi + c->msi_spis > 988 || c->line_base + FUNCTIONS >= 1020) return -1;
    if (snprintf(options, sizeof options, "guest_cid=%u,path=%s", guest_cid, vsock_dir) >= (int)sizeof options) return -1;
    C = *c;
    pci_log_level = (int)env("UVM_PCI_LOG", 0);
    bridge = env("UVM_PCI_BRIDGE", 0);
    uint32_t n = env("UVM_PCI_MSI", 1);
    msi_messages = n >= 4 ? 4 : n >= 2 ? 2 : n;
    msix_vectors = env("UVM_PCI_MSIX", 1) ? VECTORS : 0;
    if (!sigaction(SIGPIPE, NULL, &pipe_action) && pipe_action.sa_handler == SIG_DFL) signal(SIGPIPE, SIG_IGN);
    return pci_add(pci_de_vsock_set, options, VIRTIO_TYPE_SOCK, 0x078000);
}
