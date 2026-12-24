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
