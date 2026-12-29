#include "first.h"
#include "dt.h"
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

#define PAGE 0x4000ull
#define ALIGN(x, a) (((x) + (a)-1) & ~((uint64_t)(a)-1))
#define WIDTH 1024
#define HEIGHT 768

/* m1n1 gets a tree of its own, since it reads three things that the kernel's hasn't got or says otherwise: how long the addresses are; a boot loader's version of Apple's, from which
 * it tells where the kernel's arguments say how much memory there is; and whether system integrity protection is off, which makes m1n1 2 switch a Mac's USB port to its console and
 * wait a second for that. */
static dt_node *own_tree(const boot_layout *l, const machine *m, const uint8_t *ram) {
    dt_node *root = dt_parse(ram + (l->dt_pa - m->ram_base), l->dt_size), *io = root ? dt_child(root, "arm-io") : NULL;
    if (!io) return NULL;
    dt_setstr(dt_ensure(root, "chosen"), "firmware-version", "iBoot-13822.61.10");
    dt_node *policy = dt_path(root, "chosen/asmb");
    if (policy && dt_get(policy, "lp-sip0")) dt_set64(policy, "lp-sip0", 0);
    if (!dt_get(root, "#address-cells")) dt_set32(root, "#address-cells", 2), dt_set32(root, "#size-cells", 2);
    if (!dt_get(io, "#address-cells")) dt_set32(io, "#address-cells", 2), dt_set32(io, "#size-cells", 2);
    return root;
}

int first_place(const machine *m, const boot_layout *l, uint8_t *ram, blob image, first_layout *out) {
    if (image.len < 0x1000 || l->top_pa + ALIGN(image.len, PAGE) + 0x10000000 > m->ram_base + m->ram_size) return -1;
    dt_node *tree = own_tree(l, m, ram);
    if (!tree) return -1;
    memset(out, 0, sizeof *out);
    out->width = WIDTH, out->height = HEIGHT;
    out->frame_pa = ALIGN(l->top_pa, 0x200000);
    uint64_t tree_pa = ALIGN(out->frame_pa + WIDTH * HEIGHT * 4, PAGE);
    out->bootargs_pa = tree_pa + ALIGN(dt_size(tree), PAGE);
    uint64_t base = out->bootargs_pa + PAGE, top = base + ALIGN(image.len, PAGE) + PAGE, tree_va = tree_pa - m->ram_base + l->virt_base;
    uint32_t tree_len = (uint32_t)dt_size(tree);
    dt_write(tree, ram + (tree_pa - m->ram_base));
    dt_free(tree);
    uint8_t *args = ram + (out->bootargs_pa - m->ram_base);
    memcpy(args, ram + (l->bootargs_pa - m->ram_base), PAGE);
    memcpy(args + 32, &top, 8);
    uint64_t video[6] = {out->frame_pa, 1, WIDTH * 4, WIDTH, HEIGHT, 32};
    memcpy(args + 40, video, sizeof video);
    memcpy(args + 96, &tree_va, 8);
    memcpy(args + 104, &tree_len, 4);
    memcpy(ram + (base - m->ram_base), image.data, image.len);
    out->entry_pa = base + 0x800;
    return 0;
}

/* The frames of m1n1's port: a word that says the kind, 56 bytes to it or 28 from it, and a sum over all before it. */
enum { ASK = 0x01AA55FF, WORK = 0x04AA55FF, TO = 64, FROM = 36, START_AT = 0x00b };

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static uint8_t queue[1 << 16];
static size_t first, last;
static void (*text)(char);
static void (*raw)(uint8_t);
static uint64_t entry, args;
static uint8_t frame[FROM];
static size_t have;
static int state;

static uint32_t sum(const uint8_t *p, size_t n) {
    uint32_t s = 0xDEADBEEF;
    while (n--) s = s * 31337 + (*p++ ^ 0x5A);
    return s ^ 0xADDEDBAD;
}

void first_start(void (*t)(char), void (*r)(uint8_t), uint64_t e, uint64_t a) {
    text = t, raw = r, entry = e, args = a;
    first = last = have = 0, state = 0;
}

int first_state(void) { return state; }

static void put(const uint8_t *p, size_t n) {
    for (; n && (last + 1) % sizeof queue != first; n--) queue[last] = *p++, last = (last + 1) % sizeof queue;
}

void first_send(const uint8_t *p, size_t n) {
    pthread_mutex_lock(&lock);
    put(p, n);
    pthread_mutex_unlock(&lock);
}

static void answer(void) {
    uint32_t kind, s;
    memcpy(&kind, frame, 4);
    memcpy(&s, frame + FROM - 4, 4);
    if (s != sum(frame, FROM - 4)) return;
    if (kind == WORK && state == 0) {
        state = 1;
        if (!entry) return;
        uint8_t f[TO] = {0};
        uint64_t words[3] = {START_AT, entry, args};
        kind = ASK;
        memcpy(f, &kind, 4);
        memcpy(f + 4, words, sizeof words);
        s = sum(f, TO - 4);
        memcpy(f + TO - 4, &s, 4);
        put(f, TO);
        state = 2;
    } else if (kind == ASK && state == 2) {
        int32_t good;
        memcpy(&good, frame + 4, 4);
        state = good ? -1 : 3;
    }
}

/* Its text and its frames come through the same port. */
static void byte_out(uint8_t b) {
    static const uint8_t mark[3] = {0xFF, 0x55, 0xAA};
    if (raw) raw(b);
    if (have >= 3 || (have < 3 && b == mark[have])) {
        frame[have++] = b;
        if (have == FROM) answer(), have = 0;
        return;
    }
    if (text) for (size_t i = 0; i < have; i++) text((char)frame[i]);
    have = b == mark[0];
    if (have) frame[0] = b;
    else if (text) text((char)b);
}

bool first_port(uint64_t off, bool write, uint64_t *value) {
    if (off != FIRST_STATUS && off != FIRST_OUT && off != FIRST_IN) return false;
    pthread_mutex_lock(&lock);
    if (write) {
        if (off == FIRST_OUT) byte_out((uint8_t)*value);
    } else if (off == FIRST_STATUS) {
        *value = 6 | (first != last);
    } else {
        *value = 0;
        if (off == FIRST_IN && first != last) *value = queue[first], first = (first + 1) % sizeof queue;
    }
    pthread_mutex_unlock(&lock);
    return true;
}
