#include "../src/first.h"
#include "../src/dt.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char said[4096];
static size_t n;
static void text(char c) { said[n++] = c; }

static uint32_t sum(const uint8_t *p, size_t k) {
    uint32_t s = 0xDEADBEEF;
    while (k--) s = s * 31337 + (*p++ ^ 0x5A);
    return s ^ 0xADDEDBAD;
}

static void out(const void *p, size_t k) {
    for (size_t i = 0; i < k; i++) {
        uint64_t v = ((const uint8_t *)p)[i];
        assert(first_port(FIRST_OUT, true, &v));
    }
}

static void reply(uint32_t kind, int32_t status, bool spoilt) {
    uint8_t f[36] = {0};
    memcpy(f, &kind, 4), memcpy(f + 4, &status, 4);
    uint32_t s = sum(f, 32) ^ spoilt;
    memcpy(f + 32, &s, 4);
    out(f, 36);
}

static size_t in(uint8_t *to) {
    uint64_t v;
    for (size_t k = 0;; k++) {
        assert(first_port(FIRST_STATUS, false, &v) && (v & 6) == 6);
        if (!(v & 1)) return k;
        assert(first_port(FIRST_IN, false, &v));
        to[k] = (uint8_t)v;
    }
}

int main(void) {
    uint8_t got[256];
    uint64_t v = 7, w[3];
    assert(!first_port(0, true, &v) && !first_port(0x18, false, &v));
    first_start(text, NULL, 0x123456789000, 0x42);
    out("hello\n", 6);
    reply(0x04AA55FF, 0, true);
    assert(first_state() == 0 && !in(got));
    out("\xff", 1), out("\xff\x55", 2), out("a", 1);
    reply(0x04AA55FF, 0, false);
    assert(first_state() == 2 && in(got) == 64);
    memcpy(w, got + 4, 24);
    assert(!memcmp(got, "\xff\x55\xaa\x01", 4) && w[0] == 11 && w[1] == 0x123456789000 && w[2] == 0x42);
    uint32_t s;
    memcpy(&s, got + 60, 4);
    assert(s == sum(got, 60));
    out("bye\n", 4);
    reply(0x01AA55FF, 0, false);
    assert(first_state() == 3 && !in(got));
    assert(!memcmp(said, "hello\n\xff\xff\x55" "abye\n", n) && n == 14);
    first_start(text, NULL, 0, 0);
    reply(0x04AA55FF, 0, false);
    assert(first_state() == 1 && !in(got));
    first_send((const uint8_t *)"xyz", 3);
    assert(in(got) == 3 && !memcmp(got, "xyz", 3));

    machine m = {.ram_base = 0x100000000, .ram_size = 512ull << 20};
    uint8_t *ram = calloc(1, m.ram_size);
    boot_layout l = {.bootargs_pa = m.ram_base + 0x100000, .top_pa = m.ram_base + 0x1234000, .dt_pa = m.ram_base + 0x200000, .virt_base = 0xfffffe0010000000};
    dt_node *t = calloc(1, sizeof *t), *back;
    dt_setstr(dt_ensure(t, "chosen"), "firmware-version", "uvm");
    dt_ensure(t, "arm-io/uart0");
    dt_set64(dt_ensure(t, "chosen/asmb"), "lp-sip0", 0xfff);
    l.dt_size = dt_size(t);
    dt_write(t, ram + 0x200000);
    memset(ram + 0x100000, 0x11, 0x4000);
    blob image = {calloc(1, 0x9000), 0x9000};
    memset(image.data, 0x22, image.len);
    first_layout f;
    assert(!first_place(&m, &l, ram, image, &f));
    assert(f.frame_pa >= l.top_pa && f.bootargs_pa >= f.frame_pa + (uint64_t)f.width * (uint64_t)f.height * 4 && f.entry_pa % 0x4000 == 0x800);
    const uint8_t *a = ram + (f.bootargs_pa - m.ram_base);
    memcpy(&v, a + 32, 8);
    assert(v >= f.entry_pa - 0x800 + image.len && v % 0x4000 == 0 && a[0] == 0x11 && a[88] == 0x11 && !memcmp(ram + (f.entry_pa - m.ram_base), image.data, 0x100));
    uint32_t len;
    memcpy(&v, a + 96, 8), memcpy(&len, a + 104, 4);
    back = dt_parse(ram + (v - l.virt_base), len);
    assert(back && !memcmp(dt_get(dt_path(back, "chosen"), "firmware-version")->data, "iBoot-", 6) && dt_get(dt_path(back, "arm-io"), "#size-cells"));
    memcpy(&v, dt_get(dt_path(back, "chosen/asmb"), "lp-sip0")->data, 8);
    assert(!v);
    m.ram_size = 0x2000000;
    assert(first_place(&m, &l, ram, image, &f));
    puts("m1n1's place and port: right");
}
