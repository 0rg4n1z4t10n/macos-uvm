#include "../src/own.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
    for (uint32_t version = 1; version <= 2; version++) {
        size_t entry = version == 1 ? 22 : 24;
        blob c = {calloc(1, 24 + 3 * entry), 24 + 3 * entry};
        uint32_t n = 3;
        memcpy(c.data, &version, 4);
        memcpy(c.data + 20, &n, 4);
        for (int i = 0; i < 3; i++) memset(c.data + 24 + i * entry, 0x20 * (i + 1), 20), c.data[24 + i * entry + 20] = 2;
        static const struct { uint8_t byte, at; } tries[] = {{0x10, 0}, {0x30, 1}, {0x50, 2}, {0x70, 3}};
        for (int t = 0; t < 4; t++) {
            uint8_t h[20];
            memset(h, tries[t].byte, 20);
            blob o = trust_add(c, h);
            assert(o.len == c.len + entry && o.data[20] == 4);
            assert(!memcmp(o.data + 24 + tries[t].at * entry, h, 20) && o.data[24 + tries[t].at * entry + 20] == 2);
            for (int i = 1; i < 4; i++) assert(memcmp(o.data + 24 + (i - 1) * entry, o.data + 24 + i * entry, 20) < 0);
            free(o.data);
        }
        uint8_t same[20];
        memset(same, 0x40, 20);
        blob o = trust_add(c, same);
        assert(o.len == c.len && !memcmp(o.data, c.data, c.len));
        free(o.data);
        for (uint32_t other = 1; other <= 2; other++) {
            size_t e = other == 1 ? 22 : 24;
            blob d = {calloc(1, 24 + 2 * e), 24 + 2 * e};
            uint32_t two = 2;
            memcpy(d.data, &other, 4);
            memcpy(d.data + 20, &two, 4);
            memset(d.data + 24, 0x40, 20), memset(d.data + 24 + e, 0x70, e);
            blob m = trust_merge(c, d);
            assert(m.len == c.len + entry && m.data[20] == 4 && !memcmp(m.data + 24, c.data + 24, 3 * entry));
            assert(m.data[24 + 3 * entry] == 0x70 && m.data[24 + 3 * entry + 21] == 0x70 && (version == 1 || !m.data[24 + 3 * entry + 22]));
            free(m.data);
            d.len--;
            assert(!trust_merge(c, d).data);
            free(d.data);
        }
        c.data[0] = 9;
        assert(!trust_add(c, same).data);
        free(c.data);
    }
    {
        uint8_t thin[64] = {0xcf, 0xfa, 0xed, 0xfe, 0x0c, 0, 0, 1}, fat[256] = {0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 2, 1, 0, 0, 7};
        assert(arm64_part((blob){thin, 64}).data == thin);
        thin[4] = 7;
        assert(!arm64_part((blob){thin, 64}).data && !arm64_part((blob){thin, 6}).data && intel_part((blob){thin, 64}).data == thin);
        fat[28] = 1, fat[31] = 0x0c, fat[39] = 128, fat[43] = 64;
        blob b = arm64_part((blob){fat, 256});
        assert(b.data == fat + 128 && b.len == 64);
        assert(!arm64_part((blob){fat, 191}).data && !arm64_part((blob){fat, 40}).data);
        fat[36] = 0xff;
        assert(!arm64_part((blob){fat, 256}).data);
    }
    {
        uint8_t cache[512] = "dyld_v1  x86_64", h[20], other[20];
        cache[40] = 0, cache[41] = 1, cache[48] = 128;
        const uint8_t sign[] = {0xfa, 0xde, 0x0c, 0xc0, 0, 0, 0, 80, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 20, 0xfa, 0xde, 0x0c, 0x02, 0, 0, 0, 60};
        memcpy(cache + 256, sign, sizeof sign), cache[256 + 20 + 37] = 2;
        assert(!cache_hash((blob){cache, 512}, h) && cache_hash((blob){cache, 300}, other) && cache_hash((blob){cache, 100}, other));
        memcpy(cache, "AotCache", 8), cache[73] = 1, cache[80] = 128;
        assert(!cache_hash((blob){cache, 512}, other) && !memcmp(h, other, 20));
        cache[79] = 0xff;
        assert(cache_hash((blob){cache, 512}, other));
    }
    if (argc > 1) {
        FILE *f = fopen(argv[1], "rb");
        assert(f);
        blob b = {malloc(1 << 24), 0};
        b.len = fread(b.data, 1, 1 << 24, f);
        fclose(f);
        uint8_t h[20];
        assert(!code_hash(b, h));
        for (int i = 0; i < 20; i++) printf("%02x", h[i]);
        printf("\n");
        free(b.data);
    }
    puts("own: ok");
}
