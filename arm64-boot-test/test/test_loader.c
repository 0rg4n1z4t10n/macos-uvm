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
    strcpy((char *)b.data + 0x5101, "%s: rootvp not authenticated after mounting @%s");
    w32(w32(w32(w32(b.data + 0x4400, 0xb0000000), 0x91004400), 0x94000100), 0x52800000);
    w32(b.data + 0x4500, 0xb4000100);
    w32(w32(w32(w32(b.data + 0x451c, 0x94000100), 0xb0000001), 0x91040421), 0x94000100);
    /* The check of a signed page keeps where to write its answers; its panic is in a function of its own. */
    strcpy((char *)b.data + 0x5201, "offset not aligned to cshash boundary");
    w32(w32(w32(w32(w32(b.data + 0x4800, 0xd503237f), 0xaa0403f4), 0xaa0503f3), 0x9400003d), 0xd65f03c0);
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
    dt_ensure(r, "arm-io/avp-ctrr");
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
    assert(l.nkexts == 1 && !strcmp(boot_symbol(&l, l.kc_va + 0x4200), "com.apple.kernel") && !boot_symbol(&l, l.kc_va));
    assert(l.tc_pa < l.kc_pa && l.load_start < l.tc_pa && l.dt_pa >= l.kc_pa + 0x14000 && l.ramdisk_pa > l.bootargs_pa);
    assert(rd(P(l.tc_pa)) == 0x800000001ull && *P(l.tc_pa + 8) == 0xaa);
    assert(*P(l.ramdisk_pa + sizeof rd_image - 1) == 0xbb && l.top_pa >= l.ramdisk_pa + sizeof rd_image);
    uint8_t *ba = P(l.bootargs_pa);
    assert(rd(ba + 8) == l.virt_base && rd(ba + 16) == m.ram_base && rd(ba + 32) == l.top_pa);
    assert(rd(ba + 96) - l.virt_base == l.dt_pa - m.ram_base && !strcmp((char *)ba + 108, "rd=md0 -v"));

    dt_node *t = dt_parse(P(l.dt_pa), l.dt_size);
    assert(t && dt_get(t, "serial-number")->len == 0x20 && dt_path(t, "cpus")->nkids == 1);
    assert(dt_path(t, "product") && !dt_get(dt_path(t, "product"), "has-xart"));
    assert(dt_get(dt_path(t, "chosen"), "random-seed")->len == 256 && !dt_path(t, "arm-io/avp-ctrr"));
    assert(dt_get(dt_path(t, "chosen"), "nvram-proxy-data")->len == 0x10000 && !memcmp(dt_get(dt_path(t, "chosen"), "nvram-proxy-data")->data, "3VVN", 4));
    assert(dt_path(t, "arm-io/avp-sealed-registers") && dt_path(t, "arm-io/avp-rtc") && !dt_path(t, "arm-io/pl031-rtc"));
    dt_node *map = dt_path(t, "chosen/memory-map");
    assert(rd(dt_get(map, "RAMDisk")->data) == l.ramdisk_pa && rd(dt_get(map, "AuxKC")->data) == ~0ull);
    assert(rd(dt_get(dt_path(t, "arm-io/gic"), "reg")->data + 16) == m.gicr);
    in.root_volume = "0A66D747-9AB5-488D-9686-F763DBC23041";
    in.ramdisk.len = 0;
    memset(ram, 0, 64 << 20);
    assert(!boot_place(&m, &in, ram, &l));
    t = dt_parse(P(l.dt_pa), l.dt_size);
    assert(strstr((char *)dt_get(dt_path(t, "chosen"), "root-matching")->data, "<string>0A66D747-") && !strcmp((char *)P(l.bootargs_pa) + 108, "-v"));
    dt_prop *disk = dt_get(dt_path(t, "chosen/memory-map"), "RAMDisk");
    assert(!disk || rd(disk->data) == ~0ull);
    uint32_t site = 0x4200;
    in.sites = &site, in.nsites = 1, in.halt_at = 0x440c, in.sleep_at = 0x4600, in.sleep_ms = 10;
    assert(!boot_place(&m, &in, ram, &l) && l.halt_va == l.kc_va + 0x440c && !l.root_check_va && l.sleep_va == l.kc_va + 0x4600 && l.sleep_ms == 10 && l.nsites == 1);
    for (size_t n = 0; n < in.devicetree.len; n += 7) dt_free(dt_parse(in.devicetree.data, n));
    boot_layout late = {.virt_base = 0x1000, .storage_va = {0x1400, 0x1440, 0x1100}};
    static uint8_t code[0x1000];
    const uint32_t *w = (const uint32_t *)(code + 0x400);
    assert(storage_answers_late(code, &late, 2500) && w[2] == 0x52813880 && w[3] == 0x97ffff3d && w[16] == 0xd503245f);
    late.storage_va[2] = 0;
    assert(!storage_answers_late(code, &late, 2500));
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
