#include "pci.h"
#include <signal.h>
#include <stdarg.h>
#include <xhyve/pci_emul.h>
#include <xhyve/virtio.h>

#define SLOT 1
#define VECTORS 4
#define FRAME_SIZE 0x10000
#define FRAME_TYPER 0x008
#define FRAME_SETSPI 0x040
#define FRAME_IIDR 0xfcc

#define BAR_SIZE 0x8000u
#define BAR_TABLE 0x4000u
#define BAR_PENDING 0x5000u

#define CMD_MEMORY 2
#define CMD_WRITABLE 0x0546
#define MSIX_ENABLE 0x8000
#define MSIX_MASK_ALL 0x4000

extern const struct pci_devemu *const pci_de_vsock_set;

typedef struct { uint64_t address; uint32_t data, masked; } msix_entry;
typedef struct { unsigned n; uint32_t intid[2 * VECTORS]; } irq_list;

static pci_config C;
static struct pci_devinst P = {.pi_slot = SLOT};
static struct virtio_softc *VS;
static bool running, bridge;
int pci_log_level;

/* Protected by VS->vs_mtx, like the registers in virtio.c; the thread reads per_queue without it. */
static msix_entry table[VECTORS];
static uint32_t pending;
static unsigned msi_messages, msix_vectors, cap_msi, cap_msix, cap_window;
static bool msi_was_on, per_queue = true;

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

static void trace(const char *where, unsigned page, uint32_t at, unsigned size, bool write, uint64_t v) {
    static uint8_t seen[2][SEEN_PAGES * 0x1000 / 8];
    if (!pci_log_level) return;
    uint32_t bit = page * 0x1000 + at;
    const char *name = page == SEEN_BAR && at < VI_COMMON_SIZE && common_names[at] ? common_names[at] : "";
    if (page == SEEN_BAR && at >= 24 && at < VI_COMMON_SIZE) bit += 64u * (1 + ((unsigned)VS->vs_curq & 7));
    uint8_t old = __atomic_fetch_or(&seen[write][bit / 8], (uint8_t)(1 << bit % 8), __ATOMIC_RELAXED);
    if (pci_log_level > 1 || !(old >> bit % 8 & 1))
        pci_note("%s %s+%#x size %u %s %#llx %s", write ? "write" : "read", where,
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

static bool msix_on(void) { return cap_msix && pci_get_cfgdata16(&P, (int)cap_msix + 2) & MSIX_ENABLE; }
static bool msi_on(void) { return cap_msi && !msix_on() && P.cfg[cap_msi + 2] & 1; }

static unsigned msi_granted(void) {
    unsigned n = 1u << (P.cfg[cap_msi + 2] >> 4 & 7);
    return min(n, msi_messages);
}

static void message_msi(irq_list *l, unsigned vector) {
    unsigned n = msi_granted();
    uint32_t data = pci_get_cfgdata16(&P, (int)cap_msi + 12);
    uint64_t address = pci_get_cfgdata32(&P, (int)cap_msi + 4) | (uint64_t)pci_get_cfgdata32(&P, (int)cap_msi + 8) << 32;
    message(l, address, (data & ~(n - 1)) | (vector < n ? vector : 0));
}

static void deliver_pending(irq_list *l) {
    if (!msix_on() || pci_get_cfgdata16(&P, (int)cap_msix + 2) & MSIX_MASK_ALL) return;
    for (unsigned v = 0; v < msix_vectors; v++) {
        if (!(pending >> v & 1) || table[v].masked) continue;
        pending &= ~(1u << v);
        message(l, table[v].address, table[v].data);
    }
}

void vq_interrupt(struct virtio_softc *vs, struct vqueue_info *vq) {
    irq_list l = {0};
    pthread_mutex_lock(vs->vs_mtx);
    if (vq_ring_ready(vq)) {
        vs->vs_isr |= VTCFG_ISR_QUEUES;
        if (msi_on()) {
            message_msi(&l, vq->vq_msix_idx);
        } else if (vq->vq_msix_idx < pci_intr_vectors(&P)) {
            pending |= 1u << vq->vq_msix_idx;
            deliver_pending(&l);
        }
    }
    pthread_mutex_unlock(vs->vs_mtx);
    send_all(&l);
}

int pci_intr_per_queue(UNUSED struct pci_devinst *pi) { return __atomic_load_n(&per_queue, __ATOMIC_RELAXED); }

unsigned pci_intr_vectors(UNUSED struct pci_devinst *pi) { return msix_vectors ? msix_vectors : msi_messages; }

/* The guest may switch MSI or MSI-X off to mask it, so what came meanwhile is sent once it is on. */
static void interrupts_changed(irq_list *l) {
    bool msi = msi_on();
    __atomic_store_n(&per_queue, !msi || msi_granted() > 1, __ATOMIC_RELAXED);
    if (msi && !msi_was_on) {
        if (VS->vs_isr && (!pending || msi_granted() == 1)) pending = 1;
        for (unsigned v = 0; VS->vs_isr && v < VECTORS; v++)
            if (pending >> v & 1) message_msi(l, v);
        pending = 0;
    }
    msi_was_on = msi;
    deliver_pending(l);
}

/* BAR 0 */

static uint64_t bar_access(uint32_t at, unsigned size, bool write, uint64_t v, irq_list *l) {
    uint32_t in_page = at & 0xfff;
    if (at >= BAR_SIZE || in_page + size > 0x1000) return ones(size);
    if (at < VI_BAR_SIZE) {
        if (write) vi_pci_write(0, &P, 0, at, (int)size, v);
        else v = vi_pci_read(0, &P, 0, at, (int)size);
        if (!VS->vs_status) pending = 0;
        return v;
    }
    if (at - in_page == BAR_TABLE && in_page + size <= msix_vectors * sizeof table[0]) {
        if (!write) {
            v = 0;
            memcpy(&v, (char *)table + in_page, size);
            return v;
        }
        memcpy((char *)table + in_page, &v, size);
        table[in_page / sizeof table[0]].address &= ~3ull;
        table[in_page / sizeof table[0]].masked &= 1;
        interrupts_changed(l);
        return v;
    }
    if (at == BAR_PENDING && !write) return pending;
    return 0;
}

/* Configuration space */

static uint32_t put_capability(uint32_t at, uint8_t id, uint8_t len) {
    static uint8_t *link = &P.cfg[0x34];
    *link = (uint8_t)at;
    link = &P.cfg[at + 1];
    P.cfg[at] = id;
    P.cfg[at + 2] = len;
    return at + ((len + 3u) & ~3u);
}

static uint32_t put_virtio(uint32_t at, uint8_t type, uint8_t len, uint32_t offset, uint32_t length) {
    P.cfg[at + 3] = type;
    pci_set_cfgdata32(&P, (int)at + 8, offset);
    pci_set_cfgdata32(&P, (int)at + 12, length);
    return put_capability(at, 9, len);
}

static uint32_t env(const char *name, uint32_t otherwise) {
    const char *s = getenv(name);
    return s && *s ? (uint32_t)strtoul(s, NULL, 0) : otherwise;
}

static void build_config(void) {
    memset(P.cfg, 0, sizeof P.cfg);
    pci_set_cfgdata16(&P, 0x00, (uint16_t)env("UVM_PCI_VENDOR", VIRTIO_VENDOR));
    pci_set_cfgdata16(&P, 0x02, (uint16_t)env("UVM_PCI_DEVICE", VIRTIO_DEV_SOCK));
    pci_set_cfgdata16(&P, 0x06, 0x0010);
    pci_set_cfgdata32(&P, 0x08, env("UVM_PCI_CLASS", 0x078000) << 8 | (env("UVM_PCI_REVISION", 1) & 0xff));
    pci_set_cfgdata16(&P, 0x2c, (uint16_t)env("UVM_PCI_SUBVENDOR", VIRTIO_VENDOR));
    pci_set_cfgdata16(&P, 0x2e, (uint16_t)env("UVM_PCI_SUBDEVICE", 0x1100));
    memcpy(P.writable + 0x04, &(uint16_t){CMD_WRITABLE}, 2);
    P.writable[0x0c] = P.writable[0x3c] = 0xff;
    memcpy(P.writable + 0x10, &(uint32_t){~(BAR_SIZE - 1)}, 4);

    uint32_t at = 0x40, n = env("UVM_PCI_MSI", 1);
    msi_messages = n >= 4 ? 4 : n >= 2 ? 2 : n;
    msix_vectors = env("UVM_PCI_MSIX", 1) ? VECTORS : 0;
    if (msi_messages) {
        cap_msi = at;
        at = put_capability(at, 5, 16);
        pci_set_cfgdata16(&P, (int)cap_msi + 2, (uint16_t)(0x80 | (msi_messages / 2) << 1));
        P.writable[cap_msi + 2] = 0x71;
        memset(P.writable + cap_msi + 4, 0xff, 10);
        P.writable[cap_msi + 4] = 0xfc;
    }
    if (msix_vectors) {
        cap_msix = at;
        at = put_capability(at, 0x11, 12);
        pci_set_cfgdata16(&P, (int)cap_msix + 2, (uint16_t)(msix_vectors - 1));
        pci_set_cfgdata32(&P, (int)cap_msix + 4, BAR_TABLE);
        pci_set_cfgdata32(&P, (int)cap_msix + 8, BAR_PENDING);
        P.writable[cap_msix + 3] = 0xc0;
    }
    at = put_virtio(at, 1, 16, VI_BAR_COMMON, VI_COMMON_SIZE);
    pci_set_cfgdata32(&P, (int)at + 16, VI_NOTIFY_MULTIPLIER);
    at = put_virtio(at, 2, 20, VI_BAR_NOTIFY, 0x1000);
    at = put_virtio(at, 3, 16, VI_BAR_ISR, 1);
    at = put_virtio(at, 4, 16, VI_BAR_DEVICE, (uint32_t)VS->vs_vc->vc_cfgsize);
    cap_window = at;
    put_virtio(at, 5, 20, 0, 0);
    P.writable[cap_window + 4] = 0xff;
    memset(P.writable + cap_window + 8, 0xff, 12);
}

/* The virtio capability that reaches the BAR through configuration space. */
static void window_access(bool write, irq_list *l) {
    uint32_t at = pci_get_cfgdata32(&P, (int)cap_window + 8), size = pci_get_cfgdata32(&P, (int)cap_window + 12);
    uint32_t data = pci_get_cfgdata32(&P, (int)cap_window + 16);
    if (P.cfg[cap_window + 4] || (size != 1 && size != 2 && size != 4) || at % size) return;
    uint64_t v = bar_access(at, size, write, data & ones(size), l);
    if (!write) pci_set_cfgdata32(&P, (int)cap_window + 16, (uint32_t)v);
}

static uint64_t config_access(uint32_t at, unsigned size, bool write, uint64_t v, irq_list *l) {
    bool window = at < cap_window + 20 && at + size > cap_window + 16;
    if (!write) {
        if (window) window_access(false, l);
        v = 0;
        if (at < sizeof P.cfg) memcpy(&v, P.cfg + at, min(size, sizeof P.cfg - at));
        return v;
    }
    uint32_t bar = pci_get_cfgdata32(&P, 0x10), command = P.cfg[4];
    for (unsigned i = 0; i < size && at + i < sizeof P.cfg; i++) {
        uint8_t mask = P.writable[at + i], byte = (uint8_t)(v >> 8 * i);
        P.cfg[at + i] = (uint8_t)((P.cfg[at + i] & ~mask) | (byte & mask));
    }
    if (bar != pci_get_cfgdata32(&P, 0x10) || command != P.cfg[4])
        NOTE("command %#x, BAR 0 at %#x", P.cfg[4], pci_get_cfgdata32(&P, 0x10));
    if (window) window_access(true, l);
    interrupts_changed(l);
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
    if (function != SLOT << 3) {
        if (function < 256) trace("absent function", SEEN_ABSENT, (uint32_t)function, size, write, write ? v : ones(size));
        return ones(size);
    }
    pthread_mutex_lock(VS->vs_mtx);
    v = config_access(at, size, write, v, &l);
    trace("config", SEEN_CONFIG, at, size, write, v);
    pthread_mutex_unlock(VS->vs_mtx);
    send_all(&l);
    return v;
}

static uint64_t memory_access(uint64_t pa, unsigned size, bool write, uint64_t v) {
    irq_list l = {0};
    pthread_mutex_lock(VS->vs_mtx);
    uint64_t at = pa - pci_get_cfgdata32(&P, 0x10);
    if (at < BAR_SIZE && P.cfg[4] & CMD_MEMORY) {
        if (write) trace("BAR", SEEN_BAR + (unsigned)(at >> 12), at & 0xfff, size, write, v);
        v = bar_access((uint32_t)at, size, write, v, &l);
        if (!write) trace("BAR", SEEN_BAR + (unsigned)(at >> 12), at & 0xfff, size, write, v);
    } else {
        v = ones(size);
    }
    pthread_mutex_unlock(VS->vs_mtx);
    send_all(&l);
    return v;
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
    if (at < 0x1000) trace("MSI frame", SEEN_FRAME, at, size, write, v & ones(size));
    return v;
}

bool pci_access(uint64_t pa, unsigned size, bool write, uint64_t *value) {
    if (!__atomic_load_n(&running, __ATOMIC_ACQUIRE)) return false;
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

int pci_start(const pci_config *c, uint32_t guest_cid, const char *vsock_dir) {
    char options[256];
    struct sigaction pipe_action;
    if (VS || !c->ram || !c->interrupt || strchr(vsock_dir, ',')) return -1;
    if (c->mem + c->mem_size > 1ull << 32 || c->mem_size < BAR_SIZE || c->msi_base_spi + c->msi_spis > 988) return -1;
    if (snprintf(options, sizeof options, "guest_cid=%u,path=%s", guest_cid, vsock_dir) >= (int)sizeof options) return -1;
    C = *c;
    pci_log_level = (int)env("UVM_PCI_LOG", 0);
    bridge = env("UVM_PCI_BRIDGE", 0);
    if (!sigaction(SIGPIPE, NULL, &pipe_action) && pipe_action.sa_handler == SIG_DFL) signal(SIGPIPE, SIG_IGN);
    if (pci_de_vsock_set->pe_init(&P, options)) return -1;
    VS = P.pi_arg;
    VS->vs_vc->vc_hv_caps |= VIRTIO_F_VERSION_1 | (env("UVM_PCI_INDIRECT", 0) ? VIRTIO_RING_F_INDIRECT_DESC : 0);
    build_config();
    for (int i = 0; i < VECTORS; i++) table[i].masked = 1;
    __atomic_store_n(&running, true, __ATOMIC_RELEASE);
    return 0;
}
