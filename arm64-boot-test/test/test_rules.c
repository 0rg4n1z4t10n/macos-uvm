#include "../src/rules.h"
#include "../guest/rules.h"
#include <assert.h>
#include <openssl/sha.h>
#include <stdio.h>

static void put32(uint8_t *p, uint32_t v) { v = __builtin_bswap32(v); memcpy(p, &v, 4); }

enum { PAGE = 4096, PAGES = 5, SIGN = PAGES * PAGE, HASHES = 88, CODE = HASHES + 32 * PAGES };
static void cache(uint8_t *c, size_t path) {
    static const char text[] = "x\0/usr/lib/libsandbox.1.dylib\0%s\0sandbox_create_params\0y";
    uint64_t at = SIGN, len = 20 + CODE;
    for (int i = 0; i < SIGN; i++) c[i] = (uint8_t)(i * 7 + i / 251);
    memcpy(c, "dyld_v1  arm64e", 16);
    memcpy(c + 40, &at, 8);
    memcpy(c + 48, &len, 8);
    if (path) memcpy(c + path, text, sizeof text);
    uint8_t *s = c + SIGN, *d = s + 20;
    memset(s, 0, 20 + CODE);
    put32(s, 0xfade0cc0), put32(s + 4, 20 + CODE), put32(s + 8, 1), put32(s + 16, 20);
    put32(d, 0xfade0c02), put32(d + 4, CODE), put32(d + 16, HASHES), put32(d + 28, PAGES), put32(d + 32, SIGN);
    d[36] = 32, d[37] = 2, d[39] = 12;
    for (int i = 0; i < PAGES; i++) SHA256(c + i * PAGE, PAGE, d + HASHES + 32 * i);
}
static void sums_right(const uint8_t *c) {
    uint8_t h[32];
    for (int i = 0; i < PAGES; i++) SHA256(c + i * PAGE, PAGE, h), assert(!memcmp(h, c + SIGN + 20 + HASHES + 32 * i, 32));
}

int main(void) {
    size_t len = 24 * PAGE, second = 8 * PAGE;
    uint8_t *disk = calloc(1, len), *before = malloc(len), hashes[2][20], want[20], h[32];
    for (int cut = 0; cut < 3; cut++) {
        size_t path = (size_t[]){3 * PAGE + 100, 3 * PAGE - 12, 2 * PAGE - 31}[cut];
        cache(disk + PAGE, 0), cache(disk + second, path);
        memcpy(before, disk, len);
        assert(caches_change(disk, len, CHANGE_RULES, hashes, 2) == 1);
        assert(!strcmp((char *)disk + second + path + 2, RULES_LIBRARY) && !strcmp((char *)disk + second + path + 2 + 28, "%s"));
        sums_right(disk + PAGE), sums_right(disk + second);
        assert(!memcmp(disk, before, second));
        SHA256(disk + second + SIGN + 20, CODE, h);
        memcpy(want, h, 20);
        assert(!memcmp(want, hashes[0], 20));
        assert(caches_change(disk, len, CHANGE_RULES, hashes, 2) == 0);
    }
    static const uint32_t counts[] = {0x8b081d20, 0x9101c008, 0x12800009, 0xb8290108, 0xb9405401};
    cache(disk + second, 500);
    memcpy(disk + second + 2 * PAGE - 12, counts, sizeof counts);
    assert(!memcmp(memcpy(before, disk, len), disk, len) && caches_change(disk, len, CHANGE_ORDER, hashes, 2) == 1);
    for (size_t i = 0, n = 0; i < second + SIGN; i++) if (disk[i] != before[i]) assert(!n++ && i == second + 2 * PAGE + 2 && disk[i] == 0xa9 && before[i] == 0x29);
    uint32_t now;
    memcpy(&now, disk + second + 2 * PAGE, 4);
    assert(now == 0xb8a90108);
    SHA256(disk + second + 2 * PAGE, PAGE, h);
    assert(!memcmp(h, disk + second + SIGN + 20 + HASHES + 32 * 2, 32) && caches_change(disk, len, CHANGE_ORDER, hashes, 2) == 0);

    cache(disk + second, 500);
    disk[second + SIGN + 20 + 37] = 1;
    assert(caches_change(disk, len, CHANGE_RULES, hashes, 2) == -1);

    size_t a, b, c;
    rule *x = rule_make("one\nK=V\n", NULL, 0, "bytes", 5, &a), *y = rule_make("two\n", "name", 5, "other bytes", 11, &b), *z = rule_make("one\nK=W\n", NULL, 0, "third", 5, &c);
    uint8_t *f = malloc(a + b + c);
    memcpy(f, x, a), memcpy(f + a, y, b), memcpy(f + a + b, z, c);
    const rule *r = rule_find(f, a + b + c, "two\n");
    assert(r && !strcmp(rule_builtin(r), "name") && !memcmp(rule_data(r), "other bytes", 11));
    assert((r = rule_find(f, a + b + c, "one\nK=W\n")) && !memcmp(rule_data(r), "third", 5));
    assert(!rule_find(f, a + b + c, "one\n") && !rule_find(f, a + b + c - 1, "one\nK=W\n") && !rule_find(NULL, 0, "two\n"));

    blob none = {NULL, 0}, all = rules_add(none, (blob){f, a + b}), more = rules_add(all, (blob){f, a + b + c});
    assert(all.len == a + b && more.len == a + b + c && !memcmp(more.data, f, more.len));
    assert(!rules_add(more, (blob){f, a + b + c}).data && !rules_add(more, none).data);
    f[a + sizeof(rule)] ^= 1; /* a changed text is no rule any more, and the next one still is */
    blob part = rules_add(none, (blob){f, a + b + c});
    assert(part.len == a + c && !rule_find(part.data, part.len, "two\n"));
    for (size_t i = 0; i < a + b + c; i++) {
        uint8_t was = f[i];
        for (int v = 0; v < 256; v += 51) {
            f[i] = (uint8_t)v;
            uint8_t *own = malloc(a + b + c - i % 9);
            memcpy(own, f, a + b + c - i % 9);
            blob o = rules_add(none, (blob){own, a + b + c - i % 9});
            free(o.data), free(own);
        }
        f[i] = was;
    }
    static uint8_t many[RULES_KEPT_MOST / 4 * 5];
    size_t filled = 0;
    static char big[100000];
    for (int i = 0; filled + sizeof big + 200 < sizeof many; i++) {
        char text[32];
        size_t len;
        snprintf(text, sizeof text, "many\nN=%d\n", i);
        rule *m = rule_make(text, NULL, 0, big, sizeof big, &len);
        memcpy(many + filled, m, len), filled += len, free(m);
    }
    blob full = rules_add(none, (blob){many, filled});
    assert(full.data && full.len <= RULES_KEPT_MOST && full.len > RULES_KEPT_MOST - sizeof big - 200 && !rules_add(full, (blob){many, filled}).data);
    puts("rules: ok");
}
