/*
 * QEMU TCG plugin that counts what would leave the guest under hardware
 * virtualization: port I/O by port, MMIO by page, CPUID, MSRs, HLT, and the
 * first touch of each 4 KB page of memory. A write of a timeline mark to port
 * 0xB1D4 starts a new row. Firmware maps memory one to one, so instruction
 * addresses are taken as physical.
 *
 * -plugin exits.so,out=FILE[,pages=FILE] (pages: each first touch, with the
 * instruction that made it)
 */
#include <glib.h>
#include <inttypes.h>
#include <stdio.h>
#include <string.h>
#include <qemu-plugin.h>

QEMU_PLUGIN_EXPORT int qemu_plugin_version = QEMU_PLUGIN_VERSION;

enum { C_IN, C_OUT, C_MMIO, C_CPUID, C_RDMSR, C_WRMSR, C_CR, C_OTHER, C_PAGE_X, C_PAGE_R, C_PAGE_W, C_INSN, NC };
static const char *names[NC] = { "in", "out", "mmio", "cpuid", "rdmsr", "wrmsr", "cr", "hlt/inv", "pgX", "pgR", "pgW", "insn" };
static uint64_t cur[NC], total[NC];
static GHashTable *ports, *mmio, *msrs, *cpuids, *pages;
static struct qemu_plugin_register *r_ax, *r_cx, *r_dx;
static FILE *out, *page_log;
static uint64_t last_tb;
static bool header;

static uint64_t reg(struct qemu_plugin_register *r)
{
    GByteArray *b = g_byte_array_new();
    uint64_t v = 0;
    if (r && qemu_plugin_read_register(r, b) > 0) {
        memcpy(&v, b->data, MIN(b->len, 8));
    }
    g_byte_array_free(b, TRUE);
    return v;
}

static void bump(GHashTable *t, uint64_t k)
{
    gpointer key = GSIZE_TO_POINTER(k);
    g_hash_table_insert(t, key, GSIZE_TO_POINTER(GPOINTER_TO_SIZE(g_hash_table_lookup(t, key)) + 1));
}

static void row(const char *tag)
{
    int i;
    if (!header) {
        fprintf(out, "%-14s", "until");
        for (i = 0; i < NC; i++) {
            fprintf(out, " %8s", names[i]);
        }
        fprintf(out, "\n");
        header = true;
    }
    fprintf(out, "%-14s", tag);
    for (i = 0; i < NC; i++) {
        fprintf(out, " %8" PRIu64, cur[i]);
        total[i] += cur[i];
        cur[i] = 0;
    }
    if (page_log) {
        fprintf(page_log, "-- %s\n", tag);
    }
    fprintf(out, "\n");
    fflush(out);
}

static uint32_t mark_value;

static void on_io(unsigned vcpu, void *ud)
{
    uint64_t v = GPOINTER_TO_SIZE(ud);
    bool is_out = v & 1, dx = v & 2;
    uint32_t port = dx ? reg(r_dx) & 0xffff : v >> 8;

    cur[is_out ? C_OUT : C_IN]++;
    bump(ports, port << 1 | is_out);
    if (is_out && port == 0xB1D8) {
        mark_value = reg(r_ax);
    }
    if (is_out && port == 0xB1D4) {
        uint32_t a = reg(r_ax);
        char tag[32];
        snprintf(tag, sizeof(tag), "%.4s %x", (char *)&a, mark_value);
        mark_value = 0;
        row(tag);
    }
}

static void on_cpuid(unsigned vcpu, void *ud) { cur[C_CPUID]++; bump(cpuids, reg(r_ax) & 0xffffffff); }
static void on_msr(unsigned vcpu, void *ud)
{
    bool w = GPOINTER_TO_SIZE(ud);
    cur[w ? C_WRMSR : C_RDMSR]++;
    bump(msrs, (reg(r_cx) & 0xffffffff) << 1 | w);
}
static void on_count(unsigned vcpu, void *ud) { cur[GPOINTER_TO_SIZE(ud)]++; }

static void touch(uint64_t page, int kind)
{
    gpointer key = GSIZE_TO_POINTER(page + 1);
    if (!g_hash_table_contains(pages, key)) {
        g_hash_table_add(pages, key);
        cur[kind]++;
        if (page_log) {
            fprintf(page_log, "%s %" PRIx64 " from %" PRIx64 "\n", names[kind], page << 12, last_tb);
        }
    }
}

static void on_mem(unsigned vcpu, qemu_plugin_meminfo_t info, uint64_t vaddr, void *ud)
{
    struct qemu_plugin_hwaddr *h = qemu_plugin_get_hwaddr(info, vaddr);
    if (!h) {
        return;
    }
    if (qemu_plugin_hwaddr_is_io(h)) {
        cur[C_MMIO]++;
        bump(mmio, vaddr & ~0xfULL);
    } else {
        touch(vaddr >> 12, qemu_plugin_mem_is_store(info) ? C_PAGE_W : C_PAGE_R);
    }
}

static void on_tb_exec(unsigned vcpu, void *ud)
{
    uint64_t v = GPOINTER_TO_SIZE(ud);
    cur[C_INSN] += v & 0xffff;
    last_tb = v >> 16;
    touch(v >> 28, C_PAGE_X);
}

static void on_tb(qemu_plugin_id_t id, struct qemu_plugin_tb *tb)
{
    size_t n = qemu_plugin_tb_n_insns(tb), i;
    uint64_t start = qemu_plugin_tb_vaddr(tb);

    qemu_plugin_register_vcpu_tb_exec_cb(tb, on_tb_exec, QEMU_PLUGIN_CB_NO_REGS,
                                         GSIZE_TO_POINTER(start << 16 | n));
    for (i = 0; i < n; i++) {
        struct qemu_plugin_insn *insn = qemu_plugin_tb_get_insn(tb, i);
        uint8_t b[16];
        size_t len = qemu_plugin_insn_data(insn, b, sizeof(b)), p = 0;
        while (p < len && (b[p] == 0x66 || b[p] == 0xF2 || b[p] == 0xF3 || (b[p] & 0xF0) == 0x40 || b[p] == 0x67 || b[p] == 0x2E)) {
            if ((b[p] & 0xF0) == 0x40 && qemu_plugin_insn_size(insn) == p + 1) {
                break;
            }
            p++;
        }
        if (p >= len) {
            continue;
        }
        switch (b[p]) {
        case 0xE4: case 0xE5: case 0xE6: case 0xE7:
            qemu_plugin_register_vcpu_insn_exec_cb(insn, on_io, QEMU_PLUGIN_CB_R_REGS,
                GSIZE_TO_POINTER((size_t)b[p + 1] << 8 | (b[p] >= 0xE6)));
            break;
        case 0xEC: case 0xED: case 0x6C: case 0x6D:
            qemu_plugin_register_vcpu_insn_exec_cb(insn, on_io, QEMU_PLUGIN_CB_R_REGS, GSIZE_TO_POINTER(2));
            break;
        case 0xEE: case 0xEF: case 0x6E: case 0x6F:
            qemu_plugin_register_vcpu_insn_exec_cb(insn, on_io, QEMU_PLUGIN_CB_R_REGS, GSIZE_TO_POINTER(3));
            break;
        case 0xF4:
            qemu_plugin_register_vcpu_insn_exec_cb(insn, on_count, QEMU_PLUGIN_CB_NO_REGS, GSIZE_TO_POINTER(C_OTHER));
            break;
        case 0x0F:
            switch (p + 1 < len ? b[p + 1] : 0) {
            case 0xA2:
                qemu_plugin_register_vcpu_insn_exec_cb(insn, on_cpuid, QEMU_PLUGIN_CB_R_REGS, NULL);
                break;
            case 0x32: case 0x30:
                qemu_plugin_register_vcpu_insn_exec_cb(insn, on_msr, QEMU_PLUGIN_CB_R_REGS,
                    GSIZE_TO_POINTER(b[p + 1] == 0x30));
                break;
            case 0x20: case 0x22: case 0x21: case 0x23:
                qemu_plugin_register_vcpu_insn_exec_cb(insn, on_count, QEMU_PLUGIN_CB_NO_REGS, GSIZE_TO_POINTER(C_CR));
                break;
            case 0x08: case 0x09:
                qemu_plugin_register_vcpu_insn_exec_cb(insn, on_count, QEMU_PLUGIN_CB_NO_REGS, GSIZE_TO_POINTER(C_OTHER));
                break;
            }
            break;
        }
        qemu_plugin_register_vcpu_mem_cb(insn, on_mem, QEMU_PLUGIN_CB_NO_REGS, QEMU_PLUGIN_MEM_RW, NULL);
    }
}

static void on_init(qemu_plugin_id_t id, unsigned vcpu)
{
    GArray *regs = qemu_plugin_get_registers();
    guint i;
    for (i = 0; i < regs->len; i++) {
        qemu_plugin_reg_descriptor *d = &g_array_index(regs, qemu_plugin_reg_descriptor, i);
        if (!strcmp(d->name, "rax")) r_ax = d->handle;
        if (!strcmp(d->name, "rcx")) r_cx = d->handle;
        if (!strcmp(d->name, "rdx")) r_dx = d->handle;
    }
}

static gint by_count(gconstpointer a, gconstpointer b, gpointer t)
{
    gsize x = GPOINTER_TO_SIZE(g_hash_table_lookup(t, a)), y = GPOINTER_TO_SIZE(g_hash_table_lookup(t, b));
    return x < y ? 1 : x > y ? -1 : 0;
}

static void dump(const char *title, GHashTable *t, bool rw)
{
    GList *k = g_list_sort_with_data(g_hash_table_get_keys(t), by_count, t), *l;
    int n = 0;
    fprintf(out, "%s:", title);
    for (l = k; l && n < 40; l = l->next, n++) {
        gsize key = GPOINTER_TO_SIZE(l->data);
        fprintf(out, " %s%zx=%zu", rw ? (key & 1 ? "w" : "r") : "", rw ? key >> 1 : key,
                GPOINTER_TO_SIZE(g_hash_table_lookup(t, l->data)));
    }
    fprintf(out, "\n");
    g_list_free(k);
}

static void on_exit_cb(qemu_plugin_id_t id, void *p)
{
    row("end");
    memcpy(cur, total, sizeof(cur));
    row("total");
    dump("ports", ports, true);
    dump("mmio", mmio, false);
    dump("msrs", msrs, true);
    dump("cpuid", cpuids, false);
    fclose(out);
}

QEMU_PLUGIN_EXPORT int qemu_plugin_install(qemu_plugin_id_t id, const qemu_info_t *info, int argc, char **argv)
{
    int i;
    out = stderr;
    for (i = 0; i < argc; i++) {
        if (g_str_has_prefix(argv[i], "out=")) {
            out = fopen(argv[i] + 4, "w");
        } else if (g_str_has_prefix(argv[i], "pages=")) {
            page_log = fopen(argv[i] + 6, "w");
        }
    }
    ports = g_hash_table_new(NULL, NULL);
    mmio = g_hash_table_new(NULL, NULL);
    msrs = g_hash_table_new(NULL, NULL);
    cpuids = g_hash_table_new(NULL, NULL);
    pages = g_hash_table_new(NULL, NULL);
    qemu_plugin_register_vcpu_init_cb(id, on_init);
    qemu_plugin_register_vcpu_tb_trans_cb(id, on_tb);
    qemu_plugin_register_atexit_cb(id, on_exit_cb, NULL);
    return 0;
}
