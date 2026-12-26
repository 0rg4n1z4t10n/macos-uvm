#include "../src/aes.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

/* A stand-in cipher with CBC's chaining: each block is xored with the previous one and the key. */
bool aes_crypt(bool encrypt, const uint8_t *key, unsigned key_len, const uint8_t *iv, const uint8_t *in, uint8_t *out, uint32_t len) {
    static const uint8_t zero[16];
    for (uint32_t i = 0; i < len; i++) {
        const uint8_t *before = i < 16 ? (iv ? iv : zero) + i : (iv ? (encrypt ? out : in) + i - 16 : &zero[i % 16]);
        out[i] = in[i] ^ key[i % key_len] ^ *before;
    }
    return true;
}

static uint8_t ram[0x1000];
static bool mem(void *ctx, uint64_t pa, void *buf, uint32_t len, bool write) {
    (void)ctx;
    if (pa < 0x100000000 || pa + len > 0x100000000 + sizeof ram) return false;
    if (write) memcpy(ram + (pa - 0x100000000), buf, len); else memcpy(buf, ram + (pa - 0x100000000), len);
    return true;
}

static void send(aes_device *d, const uint32_t *w, int n) { while (n--) aes_write(d, 0x200, *w++); }
static void set(aes_device *d, bool encrypt) {
    uint32_t key[9] = {0x10000000u | 2u << 22 | (uint32_t)encrypt << 20 | 1u << 16, 1, 2, 3, 4, 5, 6, 7, 8}, iv[5] = {0x20000000, 9, 10, 11, 12};
    send(d, key, 9);
    send(d, iv, 5);
}
static void run(aes_device *d, uint32_t from, uint32_t to, uint32_t len) {
    uint32_t c[4] = {0x50000000 | len, 0x00010001, from, to};
    send(d, c, 4);
}

int main(void) {
    aes_device d = {.mem = mem};
    aes_write(&d, 0x1c, 0x24);
    for (int i = 0; i < 64; i++) ram[i] = (uint8_t)(i * 7);
    set(&d, true);
    run(&d, 0, 0x100, 32);
    run(&d, 32, 0x120, 32);
    assert(memcmp(ram, ram + 0x100, 64) && !aes_interrupt(&d));
    uint32_t store[2] = {0x60000001, 0x300};
    send(&d, store, 2);
    assert(!memcmp(ram + 0x300, ram + 0x130, 16));
    set(&d, false);
    run(&d, 0x100, 0x200, 64);
    assert(!memcmp(ram, ram + 0x200, 64));
    aes_write(&d, 0x200, 0x88000042);
    assert(aes_interrupt(&d) && aes_read(&d, 0x18) == 0x20 && aes_read(&d, 0x30) == 0x42);
    aes_write(&d, 0x18, 0x20);
    assert(!aes_interrupt(&d) && !d.failures);
    run(&d, 0x5000, 0, 16);
    assert(d.failures == 1 && aes_read(&d, 0x18) == 4);
    aes_write(&d, 0x18, 4);
    aes_write(&d, 0x200, 0x30000000);
    assert(d.failures == 2 && aes_read(&d, 0x0c) == 0x3f80 && aes_read(&d, 0x24) == 2);
    printf("encryption device tests passed\n");
    return 0;
}
