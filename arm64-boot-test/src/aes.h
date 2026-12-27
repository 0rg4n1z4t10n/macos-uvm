#pragma once
#include <stdbool.h>
#include <stdint.h>

/* The guest's AES engine: a command queue at 0x200, with interrupts at 0x18 and 0x1c. */
typedef struct {
    uint32_t irq_status, irq_enable, flag_info;
    uint32_t queue[9];
    unsigned queued;
    struct { uint8_t key[32]; unsigned len; bool encrypt, cbc; } keys[2];
    uint8_t iv[4][16];
    uint64_t commands, failures;
    void *ctx;
    bool (*mem)(void *ctx, uint64_t pa, void *buf, uint32_t len, bool write);
} aes_device;

uint32_t aes_read(aes_device *d, uint32_t off);
void aes_write(aes_device *d, uint32_t off, uint32_t v);
bool aes_interrupt(const aes_device *d);

/* Whole blocks only; `iv` is NULL for ECB. */
bool aes_crypt(bool encrypt, const uint8_t *key, unsigned key_len, const uint8_t *iv, const uint8_t *in, uint8_t *out, uint32_t len);
