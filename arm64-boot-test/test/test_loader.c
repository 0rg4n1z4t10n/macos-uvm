#include "../old/own_tree.h"
#include "../src/dt.h"
#include "../src/loader.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define KBASE 0xfffffe0007004000ull

static uint64_t rd(const uint8_t *p) { uint64_t v; memcpy(&v, p, 8); return v; }

static uint32_t r32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint8_t *w32(uint8_t *p, uint32_t v) { memcpy(p, &v, 4); return p + 4; }
static uint8_t *w64(uint8_t *p, uint64_t v) { memcpy(p, &v, 8); return p + 8; }

static uint8_t *segment(uint8_t *p, const char *name, uint64_t va, uint64_t vs, uint64_t fo, uint64_t fs) {
    p = w32(w32(p, 0x19), 72);
    strncpy((char *)p, name, 16);
    p = w64(w64(w64(w64(p + 16, va), vs), fo), fs);
    return w64(w64(p, 0), 0);
}

static blob make_kernel(void) {
    blob b = {calloc(1, 0x10000), 0x10000};
    uint8_t *p = b.data;
    p = w32(w32(w32(w32(p, 0xfeedfacf), 0x0100000c), 0xc0000002), 12);
    p = w32(w32(w32(w32(p, 4), 0), 0), 0);
    p = segment(p, "__TEXT", KBASE, 0x8000, 0, 0x8000);
    p = segment(p, "__DATA", KBASE + 0x8000, 0xc000, 0x8000, 0x8000);
    p = w32(w32(w32(w32(p, 5), 16 + 272), 6), 68);
    w64(p + 32 * 8, KBASE + 0x4100);
    p += 272;
    p = w32(w32(p, 0x80000035u), 48);
    p = w64(w64(p, KBASE + 0x2000), 0x2000);
    p = w32(w32(p, 32), 0);
    strcpy((char *)p, "com.apple.kernel");
    uint8_t *k = b.data + 0x2000;
    k = w32(w32(w32(w32(k, 0xfeedfacf), 0), 0), 2);
    k = w32(w32(w32(w32(k, 1), 72), 0), 0);
    segment(k, "__TEXT_EXEC", KBASE + 0x4000, 0x4000, 0x4000, 0x4000);
    w32(w32(b.data + 0x4200, 0xd4000002), 0xb5000000);
    w32(w32(b.data + 0x4300, 0xd4000002), 0xd503201f);
    /* Calls 5, 3 and 1 for keys as the kernel's assembler writes them, then call 4 as macOS 12 has it, which goes on whatever the answer is. */
    for (int i = 0, call[] = {5, 3, 1}; i < 3; i++)
        w32(w32(w32(w32(w32(w32(w32(b.data + 0x4600 + 0x40 * i, 0xd2e00000), 0xf2c00000), 0xf2b82000), 0xf2800000 | (uint32_t)call[i] << 5), 0xd2800021), 0xd4000002), 0xb5000000);
    w32(w32(w32(w32(w32(b.data + 0x46c0, 0x52800080), 0x72b82000), 0xaa0203e1), 0xd4000002), 0xd503201f);
    w32(b.data + 0x9000, 0x12345678);
    /* __TEXT may run here. The text's address, a call, then the end; and a branch to a call for the panic. */
    w32(b.data + 32 + 60, 5);
    strcpy((char *)b.data + 0x5011, "CPU halted\n");
    strcpy((char *)b.data + 0x5301, "Darwin Kernel Version 24.6.0: ");
    strcpy((char *)b.data + 0x5101, "%s: rootvp not authenticated after mounting @%s");
    w32(w32(w32(w32(b.data + 0x4400, 0xb0000000), 0x91004400), 0x94000100), 0x52800000);
    w32(b.data + 0x4500, 0xb4000100);
    w32(w32(w32(w32(b.data + 0x451c, 0x94000100), 0xb0000001), 0x91040421), 0x94000100);
    /* The check of a signed page keeps where to write its answers; its panic is in a function of its own. */
    strcpy((char *)b.data + 0x5201, "offset not aligned to cshash boundary");
    w32(w32(w32(w32(w32(b.data + 0x4800, 0xd503237f), 0xaa0403f4), 0xaa0503f3), 0x9400003d), 0xd65f03c0);
    /* A value built with DSSBS, compared, and the endless loop. Only the first is compared with what was read from the register. */
    w32(b.data + 0x49fc, 0xd5381004);
    for (int i = 0; i < 2; i++) w32(w32(w32(w32(w32(b.data + 0x4a00 + 0x80 * i, 0xd2928801), 0xf2ae8281), 0xf2c20001), 0xeb01009f), 0x54000001);
    /* A setting of the kernel: where it is, its size and, 40 bytes on, its description, as pointers that the kernel still has to put right. */
    strcpy((char *)b.data + 0x5401, "The ReleaseType from SystemVersion.plist");
    w64(b.data + 0xa000, 0x0010000000012000), w64(b.data + 0xa008, 48), w64(b.data + 0xa028, 0x0020000000005401);
    w32(w32(w32(w32(b.data + 0x4900, 0xd503237f), 0xb0000001), 0x91080421), 0x94000100);
    return b;
}

static blob make_tree(void) {
    dt_node *r = calloc(1, sizeof *r);
    dt_setstr(r, "name", "device-tree");
    dt_ensure(r, "chosen/memory-map");
    dt_setrange(dt_path(r, "chosen/memory-map"), "AuxKC", 0, 0);
    dt_set32(dt_ensure(r, "product"), "has-xart", 1);
    dt_setstr(dt_ensure(r, "cpus/cpu0"), "state", "running");
    dt_setstr(dt_ensure(r, "cpus/cpu1"), "state", "waiting");
    uint64_t ranges[3] = {0, 0, 0x100000000};
    dt_set(dt_ensure(r, "arm-io"), "ranges", ranges, 24);
    dt_ensure(r, "arm-io/gic");
    uint8_t window[28] = {0};
    dt_set(dt_ensure(r, "arm-io/pcie"), "ranges", window, 28);
    dt_set32(dt_path(r, "arm-io/pcie"), "interrupt-base", 64);
    dt_ensure(r, "arm-io/avp-ctrr");
    for (int i = 0; i < 2; i++) {
        dt_node *n = dt_ensure(r, i ? "arm-io/iosurface-mapper" : "arm-io/gfx");
        dt_set(n, "reg", (uint64_t[2]){0x4000u * (unsigned)i, 0x4000}, 16), dt_set32(n, "interrupts", 40u + (unsigned)i);
    }
    dt_ensure(r, "arm-io/avp-sealed-registers");
    dt_ensure(r, "arm-io/avp-rtc");
    dt_ensure(r, "arm-io/pl031-rtc");
    dt_ensure(r, "options");
    dt_setstr(r, "serial-number", "syscfg/SrNm/20,zeroes/20");
    dt_get(r, "serial-number")->placeholder = 1;
    blob b = {calloc(1, dt_size(r)), dt_size(r)};
    dt_write(r, b.data);
    for (size_t i = 0; i + 36 < b.len; i++)
        if (!strcmp((char *)b.data + i, "serial-number")) b.data[i + 35] |= 0x80;
    dt_free(r);
    return b;
}

int main(void) {
    static const uint8_t im4p[] = {0x30, 0x1f, 0x16, 4, 'I', 'M', '4', 'P', 0x16, 4, 'k', 'r', 'n', 'l', 0x16, 1, 'x',
                                   0x04, 4, 'b', 'v', 'x', '2', 0x30, 8, 0x02, 1, 1, 0x02, 3, 1, 0, 2};
    blob pay;
    char type[5];
    int lz;
    size_t raw;
    assert(!im4p_payload((blob){(uint8_t *)im4p, sizeof im4p}, &pay, type, &lz, &raw));
    assert(!strcmp(type, "krnl") && lz && raw == 0x10002 && pay.len == 4);
    for (size_t n = 0; n < sizeof im4p; n++) assert(im4p_payload((blob){(uint8_t *)im4p, n}, &pay, type, &lz, &raw));

    uint8_t tc[100], rd_image[5000];
    memset(tc, 0xaa, sizeof tc);
    memset(rd_image, 0xbb, sizeof rd_image);
    boot_inputs in = {.kernel = make_kernel(), .devicetree = make_tree(), .trustcache = {tc, sizeof tc},
                      .ramdisk = {rd_image, sizeof rd_image}, .bootargs = "-v", .sip_flags = 0xfff, .slide_blocks = 5};
    machine m = {.ram_base = 0x100000000, .ram_size = 512ull << 20, .gicd = 0x10000000, .gicd_size = 0x10000,
                 .gicr = 0x10010000, .gicr_size = 0x20000, .cpus = 1, .timebase = 24000000};
    uint8_t *ram = calloc(1, m.ram_size);
    boot_layout l;
    if (boot_place(&m, &in, ram, &l)) return fprintf(stderr, "%s\n", l.error), 1;
#define P(pa) (ram + ((pa)-m.ram_base))
    assert(l.kc_va == KBASE + 5 * 0x2000000ull && (l.virt_base & 0x1ffffff) == 0);
    assert(l.kc_va - l.virt_base == l.kc_pa - m.ram_base);
    assert(l.entry_pa == l.kc_pa + 0x4100);
    assert(rd(P(l.kc_pa + 0x9000)) == 0x12345678 && rd(P(l.kc_pa + 0x10000)) == 0);
    assert(l.nsites == 5 && l.site_va[0] == l.kc_va + 0x4200 && l.site_va[1] == l.kc_va + 0x4614 && l.site_va[4] == l.kc_va + 0x46cc);
    const int number[] = {-1, 5, 3, 1, 4};
    for (int how = 0; how < 4; how++) {
        bool shared = how & 1, all = how & 2;
        uint8_t *code = malloc(0x700);
        boot_layout c = {.virt_base = l.kc_va + 0x4000, .nsites = 5};
        memcpy(code, P(l.kc_pa + 0x4000), 0x700);
        for (int i = 0; i < 5; i++) assert(key_call_at(code + ((c.site_va[i] = l.site_va[i]) - c.virt_base)) == number[i]);
        assert(key_calls_change(code, &c, shared, all) == (all ? 0 : shared ? 3 : 2));
        for (int i = 0; i < 5; i++) {
            const uint8_t *at = code + (c.site_va[i] - c.virt_base);
            bool left_out = !all && (number[i] > 3 || (number[i] == 3 && shared)), stops = i < 4;
            assert(r32(at) == (left_out ? 0xaa1f03e0 : stops && !shared ? 0xd4000022 : 0xd4000002));
            assert(r32(at + 4) == (stops && !shared ? 0xb5000000 : 0xd503201f));
        }
        free(code);
    }
    assert(l.halt_va == l.kc_va + 0x440c && l.root_check_va == l.kc_va + 0x4500 && !l.sleep_va);
    assert(l.page_check_va == l.kc_va + 0x4800 && pages_unchecked(ram, &l) && r32(ram + (l.page_check_va - l.virt_base) + 16) == 0xd65f03c0);
    assert(!l.nssbs);
    assert(l.release_type_va == l.kc_va + 0x12000 && is_restore_system(ram, &l) && !strcmp((char *)ram + (l.release_type_va - l.virt_base), "Restore") && !is_restore_system(ram, &l));
    assert(l.nkexts == 1 && !strcmp(boot_symbol(&l, l.kc_va + 0x4200), "com.apple.kernel") && !boot_symbol(&l, l.kc_va));
    assert(l.tc_pa < l.kc_pa && l.load_start < l.tc_pa && l.dt_pa >= l.kc_pa + 0x14000 && l.ramdisk_pa > l.bootargs_pa);
    assert(rd(P(l.tc_pa)) == 0x800000001ull && *P(l.tc_pa + 8) == 0xaa);
    assert(*P(l.ramdisk_pa + sizeof rd_image - 1) == 0xbb && l.top_pa >= l.ramdisk_pa + sizeof rd_image);
    uint8_t *ba = P(l.bootargs_pa);
    assert(rd(ba + 8) == l.virt_base && rd(ba + 16) == m.ram_base && rd(ba + 32) == l.top_pa);
    assert(rd(ba + 96) - l.virt_base == l.dt_pa - m.ram_base && !strcmp((char *)ba + 108, "rd=md0 -v"));
    assert(l.darwin == 2406 && rd(ba + 1144) == m.ram_size && !rd(ba + 728));
    memcpy(in.kernel.data + 0x5301 + 22, "22", 2);
    memset(ba, 0xff, 0x4000);
    assert(!boot_place(&m, &in, ram, &l) && l.darwin == 2206 && rd(ba + 728) == m.ram_size && !rd(ba + 720) && !rd(ba + 1144));
    assert(l.nssbs == 1 && l.ssbs_va[0] == l.kc_va + 0x4a08 && without_ssbs(ram, &l) == 1 && r32(ram + (l.ssbs_va[0] - l.virt_base)) == 0xf2c00001);
    dt_node *t = dt_parse(P(l.dt_pa), l.dt_size);
    assert(!memcmp(dt_get(dt_path(t, "chosen"), "nvram-proxy-data")->data, "3VVN", 4));
    memcpy(in.kernel.data + 0x5301 + 22, "21.3", 4);
    assert(!boot_place(&m, &in, ram, &l) && l.darwin == 2103 && !l.vram_size && rd(P(l.bootargs_pa) + 24) == m.ram_size - 0x1000000);
    in.graphics = true;
    assert(!boot_place(&m, &in, ram, &l) && l.vram_size == 128u << 20 && rd(P(l.bootargs_pa) + 24) == m.ram_size - 0x1000000 - l.vram_size);
    t = dt_parse(P(l.dt_pa), l.dt_size);
    assert(dt_get(dt_path(t, "product"), "device-colors")->len == 4);
    assert(rd(dt_get(dt_path(t, "vram"), "reg")->data) == m.ram_base + m.ram_size - 0x1000000 - l.vram_size && rd(dt_get(dt_path(t, "vram"), "reg")->data + 8) == l.vram_size);
    blob apples = in.devicetree;
    dt_node *own = own_tree(2);
    static const char *const lines[] = {"arm-io/gfx", "arm-io/iosurface-mapper", "arm-io/aes"};
    uint32_t each = r32(dt_get(dt_path(own, "arm-io/gic"), "#interrupt-cells")->data) * 4;
    for (int i = 0; i < 3; i++) assert(dt_get(dt_path(own, lines[i]), "interrupts")->len == each);
    in.devicetree = (blob){calloc(1, dt_size(own)), dt_size(own)}, in.fine = true;
    dt_write(own, in.devicetree.data);
    memcpy(in.kernel.data + 0x5301 + 22, "20.3", 4);
    if (boot_place(&m, &in, ram, &l)) return fprintf(stderr, "macOS 11's tree: %s\n", l.error), 1;
    t = dt_parse(P(l.dt_pa), l.dt_size);
    assert(l.graphics[0].pa != l.graphics[1].pa && l.graphics[0].irq != l.graphics[1].irq && l.graphics[0].len == 0x10000 && r32(dt_get(dt_path(t, "arm-io/gfx"), "dot-pitch")->data) == FINE_SCREEN);
    in.graphics = false;
    assert(!boot_place(&m, &in, ram, &l) && !dt_path(dt_parse(P(l.dt_pa), l.dt_size), "arm-io/gfx"));
    in.devicetree = apples;
    memcpy(in.kernel.data + 0x5301 + 22, "21.3", 4);
    assert(!boot_place(&m, &in, ram, &l));
    t = dt_parse(P(l.dt_pa), l.dt_size);
    const uint8_t *store = dt_get(dt_path(t, "chosen"), "nvram-proxy-data")->data;
    static const char *const names[] = {"2nvram", "2common", "2system", "wwwwwwwwwwww"};
    uint32_t at = 0, low = 1, high = 0, parts = 0;
    for (; at < 0x10000; parts++) {
        uint32_t sum = store[at], len = (store[at + 2] | store[at + 3] << 8) * 16u;
        for (int i = 2; i < 16; i++) sum += store[at + i];
        while (sum > 0xff) sum = (sum & 0xff) + (sum >> 8);
        assert(parts < 4 && len >= 16 && sum == store[at + 1] && !strncmp((const char *)store + at + 4, names[parts], 12));
        at += len;
    }
    assert(at == 0x10000 && parts == 4);
    for (int i = 20; i < 0x10000; i++) low = (low + store[i]) % 65521, high = (high + low) % 65521;
    assert((uint32_t)rd(store + 16) == (high << 16 | low));
    memcpy(in.kernel.data + 0x5301 + 22, "21.4", 4);
    assert(!boot_place(&m, &in, ram, &l) && !strncmp((const char *)dt_get(dt_path(dt_parse(P(l.dt_pa), l.dt_size), "chosen"), "nvram-proxy-data")->data + 4, "2nvram", 12));
    memcpy(in.kernel.data + 0x5301 + 22, "21.5", 4);
    assert(!boot_place(&m, &in, ram, &l) && !memcmp(dt_get(dt_path(dt_parse(P(l.dt_pa), l.dt_size), "chosen"), "nvram-proxy-data")->data, "3VVN", 4));
    memcpy(in.kernel.data + 0x5301 + 22, "22.6", 4);
    static char many[700];
    memset(many, 'a', sizeof many - 1);
    in.bootargs = many;
    assert(boot_place(&m, &in, ram, &l) && strstr(l.error, "too long"));
    memcpy(in.kernel.data + 0x5301 + 22, "23", 2);
    assert(!boot_place(&m, &in, ram, &l));
    in.bootargs = "-v";
    assert(!boot_place(&m, &in, ram, &l));

    t = dt_parse(P(l.dt_pa), l.dt_size);
    assert(t && dt_get(t, "serial-number")->len == 0x20 && dt_path(t, "cpus")->nkids == 1);
    assert(dt_path(t, "product") && !dt_get(dt_path(t, "product"), "has-xart"));
    assert(dt_get(dt_path(t, "chosen"), "random-seed")->len == 256 && !dt_path(t, "arm-io/avp-ctrr"));
    assert(dt_get(dt_path(t, "chosen"), "nvram-proxy-data")->len == 0x10000 && !memcmp(dt_get(dt_path(t, "chosen"), "nvram-proxy-data")->data, "3VVN", 4));
    assert(dt_path(t, "arm-io/avp-sealed-registers") && dt_path(t, "arm-io/avp-rtc") && !dt_path(t, "arm-io/pl031-rtc"));
    dt_node *map = dt_path(t, "chosen/memory-map");
    assert(rd(dt_get(map, "RAMDisk")->data) == l.ramdisk_pa && rd(dt_get(map, "AuxKC")->data) == ~0ull);
    assert(rd(dt_get(dt_path(t, "arm-io/gic"), "reg")->data + 16) == m.gicr);
    assert(dt_get(dt_path(t, "arm-io/gic"), "reg")->len == 32 && !l.pci_lines);
    dt_node *old = dt_parse(in.devicetree.data, in.devicetree.len);
    m.ecam = 0x40000000, m.ecam_size = 0x10000000, m.pci_mem = 0x50000000, m.pci_mem_size = 0x10000000, m.msi_frame = 0x1fff0000;
    for (int with = 0; with < 2; with++) {
        if (with) dt_set32(dt_path(old, "arm-io/pcie"), "msi-frame-index", 0);
        blob again = {malloc(dt_size(old)), dt_size(old)}, before = in.devicetree;
        dt_write(old, again.data);
        in.devicetree = again;
        assert(!boot_place(&m, &in, ram, &l));
        t = dt_parse(P(l.dt_pa), l.dt_size);
        assert(dt_get(dt_path(t, "arm-io/gic"), "reg")->len == (with ? 48 : 32) && l.pci_lines == !with && l.pci_line_base == (with ? 0 : 64));
        assert(rd(dt_get(dt_path(t, "arm-io/pcie"), "ranges")->data + 4) == m.pci_mem);
        in.devicetree = before;
    }
    dt_node *eleven = dt_parse(in.devicetree.data, in.devicetree.len);
    dt_set(dt_path(eleven, "arm-io/gic"), "gicr-cpu-phys-id-list", "", 0);
    blob asks = {malloc(dt_size(eleven)), dt_size(eleven)}, asked_before = in.devicetree;
    dt_write(eleven, asks.data);
    in.devicetree = asks;
    assert(!boot_place(&m, &in, ram, &l));
    t = dt_parse(P(l.dt_pa), l.dt_size);
    dt_prop *halves = dt_get(dt_path(t, "arm-io/gic"), "reg"), *ids = dt_get(dt_path(t, "arm-io/gic"), "gicr-cpu-phys-id-list");
    assert(ids->len == 4u * (uint32_t)m.cpus && halves->len == 16 + 16u * (uint32_t)m.cpus && rd(halves->data + 24) == m.gicr_size / (uint64_t)m.cpus);
    in.devicetree = asked_before;
    memcpy(in.kernel.data + 0x5301 + 22, "20.4", 4);
    assert(!boot_place(&m, &in, ram, &l) && l.darwin == 2004 && strstr((char *)P(l.bootargs_pa) + 108, "vm_compression_limit=131072 -v"));
    memcpy(in.kernel.data + 0x5301 + 22, "23.4", 4);
    assert(!boot_place(&m, &in, ram, &l) && !strstr((char *)P(l.bootargs_pa) + 108, "vm_compression"));
    m.ecam = 0;
    in.root_volume = "0A66D747-9AB5-488D-9686-F763DBC23041";
    in.ramdisk.len = 0;
    memset(ram, 0, 64 << 20);
    assert(!boot_place(&m, &in, ram, &l));
    t = dt_parse(P(l.dt_pa), l.dt_size);
    assert(strstr((char *)dt_get(dt_path(t, "chosen"), "root-matching")->data, "<string>0A66D747-") && !strcmp((char *)P(l.bootargs_pa) + 108, "-v"));
    dt_prop *disk = dt_get(dt_path(t, "chosen/memory-map"), "RAMDisk");
    assert(!disk || rd(disk->data) == ~0ull);
    uint32_t site = 0x4200;
    in.sites = &site, in.nsites = 1, in.halt_at = 0x440c, in.sleep_at = 0x4600, in.sleep_ms = 10, in.darwin = 2206, in.release_type_at = 0x12000;
    assert(!boot_place(&m, &in, ram, &l) && l.halt_va == l.kc_va + 0x440c && !l.root_check_va && l.sleep_va == l.kc_va + 0x4600 && l.sleep_ms == 10 && l.nsites == 1 && l.darwin == 2206);
    assert(l.release_type_va == l.kc_va + 0x12000 && is_restore_system(ram, &l));
    assert(!l.console_va[0] && !screen_can_open(ram, &l));
    /* macOS 11: a screen's opening and closing write the console's number at +0x9548, next to a word that may be written later too, in another segment. */
    uint8_t *data = in.kernel.data, *switches = data + 0x4b00;
    memcpy(data + 0x5301 + 22, "20.4", 4);
    strcpy((char *)data + 32 + 72 + 8, "__DATA_CONST");
    strcpy((char *)data + 0x5501, "kPEDisableScreen %d\n");
    w32(w32(w32(switches, 0xd503237f), 0xb0000000), 0x91140400);
    w32(w32(switches + 0x20, 0xb0000029), 0xb9054928);
    w32(w32(switches + 0x40, 0x90000049), 0xb9054928);
    w32(w32(switches + 0x60, 0xb0000029), 0xb9054933);
    w32(w32(w32(switches + 0x100, 0xd503237f), 0xb0000029), 0xb9054928);
    segment(data + 32 + 72, "__DATA_CONST", KBASE + 0x8000, 0x2000, 0x8000, 0x2000);
    in.sites = NULL;
    memset(ram, 0, 64 << 20);
    assert(!boot_place(&m, &in, ram, &l) && l.darwin == 2004 && l.console_va[0] == l.kc_va + 0x4b24 && l.console_va[1] == l.kc_va + 0x4b64);
    assert(screen_can_open(ram, &l) && r32(ram + (l.console_va[0] - l.virt_base)) == 0xd503201f && r32(ram + (l.console_va[1] - l.virt_base)) == 0xd503201f && r32(ram + (l.console_va[0] - l.virt_base) + 0x20) == 0xb9054928);
    for (size_t n = 0; n < in.devicetree.len; n += 7) dt_free(dt_parse(in.devicetree.data, n));
    boot_layout late = {.virt_base = 0x1000, .storage_va = {0x1400, 0x1440, 0x1100}};
    static uint8_t code[0x1000];
    const uint32_t *w = (const uint32_t *)(code + 0x400);
    assert(storage_answers_late(code, &late, 2500) && w[2] == 0x52813880 && w[3] == 0x97ffff3d && w[16] == 0xd503245f);
    late.storage_va[2] = 0;
    assert(!storage_answers_late(code, &late, 2500));
    boot_layout clock = {.virt_base = 0x1000, .clock_va = 0x1700};
    assert(clock_waits_no_second(code, &clock) && w[0xc0] == 0xd503201f);
    clock.clock_va = 0;
    assert(!clock_waits_no_second(code, &clock));
    boot_layout counted = {.virt_base = 0x1000, .counted_va = 0x1704};
    assert(pictures_counted_once(code, &counted) && w[0xc1] == 0xd503201f && !(counted.counted_va = 0) && !pictures_counted_once(code, &counted));
    boot_layout kind = {.virt_base = 0x1000, .variant_va = 0x1800};
    uint64_t *answer = (uint64_t *)(code + 0x800);
    assert(!not_recovery(code, &kind) && !*answer);
    *answer = 0x70000000f28c828a;
    assert(not_recovery(code, &kind) && *answer == 0x70000000f288828a);
    kind.variant_va = 0;
    assert(!not_recovery(code, &kind));
    puts("loader tests passed");
    return 0;
}
