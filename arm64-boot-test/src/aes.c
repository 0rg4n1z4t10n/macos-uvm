#include "aes.h"
#include <stdlib.h>
#include <string.h>

#define IRQ_INVALID (1u << 2)
#define IRQ_FLAG (1u << 5)

#ifdef __APPLE__
#include <CommonCrypto/CommonCryptor.h>
bool aes_crypt(bool encrypt, const uint8_t *key, unsigned key_len, const uint8_t *iv, const uint8_t *in, uint8_t *out, uint32_t len) {
    size_t done = 0;
    return CCCrypt(encrypt ? kCCEncrypt : kCCDecrypt, kCCAlgorithmAES, iv ? 0 : kCCOptionECBMode, key, key_len, iv, in, len, out, len,
                   &done) == kCCSuccess && done == len;
}
#endif

static bool set_key(aes_device *d) {
    uint32_t c = d->queue[0];
    unsigned slot = c >> 27 & 1, built_in = c >> 24 & 7, len = 16 + 8 * (c >> 22 & 3);
    if ((c >> 16 & 3) > 1 || len > 32) return false;
    d->keys[slot].len = len;
    d->keys[slot].encrypt = c >> 20 & 1;
    d->keys[slot].cbc = c >> 16 & 1;
    if (built_in) memset(d->keys[slot].key, (int)(0xa0 + built_in), 32);
    else memcpy(d->keys[slot].key, &d->queue[1], len);
    return true;
}

static bool data(aes_device *d) {
    uint32_t c = d->queue[0], len = c & 0xffffff;
    uint64_t src = (uint64_t)(d->queue[1] >> 16) << 32 | d->queue[2], dst = (uint64_t)(d->queue[1] & 0xffff) << 32 | d->queue[3];
    uint8_t *iv = d->iv[c >> 25 & 3], next[16];
    unsigned slot = c >> 27 & 1;
    if (!d->keys[slot].len || len % 16) return false;
    if (!len) return true;
    uint8_t *in = malloc(len), *out = malloc(len);
    bool cbc = d->keys[slot].cbc, encrypt = d->keys[slot].encrypt;
    bool ok = in && out && d->mem(d->ctx, src, in, len, false) &&
              aes_crypt(encrypt, d->keys[slot].key, d->keys[slot].len, cbc ? iv : NULL, in, out, len);
    if (ok) {
        memcpy(next, (encrypt ? out : in) + len - 16, 16);
        ok = d->mem(d->ctx, dst, out, len, true);
        if (cbc) memcpy(iv, next, 16);
    }
    free(in);
    free(out);
    return ok;
}

static void command(aes_device *d) {
    uint32_t c = d->queue[0];
    unsigned words = 1;
    switch (c >> 28) {
    case 1: words = c >> 24 & 7 ? 1 : 5 + 2 * (c >> 22 & 3); break;
    case 2: words = 5; break;
    case 5: words = 4; break;
    case 6: words = 2; break;
    }
    if (words > 9) words = 1;
    if (d->queued < words) return;
    bool ok = true;
    switch (c >> 28) {
    case 1: ok = set_key(d); break;
    case 2: memcpy(d->iv[c >> 26 & 3], &d->queue[1], 16); break;
    case 5: ok = data(d); break;
    case 6: ok = d->mem(d->ctx, (uint64_t)(c & 0xff) << 32 | d->queue[1], d->iv[c >> 26 & 3], 16, true); break;
    case 8:
        d->flag_info = c & 0xff;
        if (c >> 27 & 1) d->irq_status |= IRQ_FLAG;
        break;
    default: ok = false;
    }
    d->commands++;
    if (!ok) {
        d->failures++;
        d->irq_status |= IRQ_INVALID;
    }
    d->queued = 0;
}

uint32_t aes_read(aes_device *d, uint32_t off) {
    switch (off) {
    case 0x0c: return 0x3f80;
    case 0x18: return d->irq_status;
    case 0x1c: return d->irq_enable;
    case 0x24: return 2;
    case 0x30: return d->flag_info;
    }
    return 0;
}

void aes_write(aes_device *d, uint32_t off, uint32_t v) {
    if (off == 0x18) d->irq_status &= ~v;
    if (off == 0x1c) d->irq_enable = v;
    if (off != 0x200) return;
    d->queue[d->queued++] = v;
    command(d);
}

bool aes_interrupt(const aes_device *d) { return d->irq_status & d->irq_enable; }
