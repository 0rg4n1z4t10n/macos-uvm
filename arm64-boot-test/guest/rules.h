/* A translated sandbox rule set in a file: many after each other. The guest writes and reads them (rules.c), the Mac puts new ones behind the old (src/rules.c). */
#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define RULE_MAGIC 0x31525655u /* UVR1 */
#define RULE_MOST (4u << 20)

typedef struct { uint32_t magic, len; uint64_t key; uint32_t text_len, builtin_len, data_len, sum; } rule; /* then the text, the built-in's name and the bytes, each with its end filled up to 8 */

static inline size_t rule_up(size_t n) { return (n + 7) & ~(size_t)7; }
static inline uint64_t rule_hash(const void *of, size_t n) {
    uint64_t h = 14695981039346656037ull;
    for (size_t i = 0; i < n; i++) h = (h ^ ((const uint8_t *)of)[i]) * 1099511628211ull;
    return h;
}
static inline uint32_t rule_sum(const void *of, size_t n) {
    uint64_t h = n, w;
    const uint8_t *p = (const uint8_t *)of;
    for (; n >= 8; p += 8, n -= 8) memcpy(&w, p, 8), h = (h ^ w) * 0x9e3779b97f4a7c15ull, h ^= h >> 29;
    for (; n; p++, n--) h = (h ^ *p) * 0x9e3779b97f4a7c15ull, h ^= h >> 29;
    return (uint32_t)(h ^ h >> 32);
}
static inline const char *rule_text(const rule *r) { return (const char *)(r + 1); }
static inline const char *rule_builtin(const rule *r) { return rule_text(r) + rule_up(r->text_len); }
static inline const char *rule_data(const rule *r) { return rule_builtin(r) + rule_up(r->builtin_len); }

/* The rule at AT, if all of it is there. */
static inline const rule *rule_at(const uint8_t *f, size_t size, size_t at) {
    if (at > size || size - at < sizeof(rule) || at & 7) return NULL;
    const rule *r = (const rule *)(f + at);
    if (r->magic != RULE_MAGIC || r->len > size - at || r->len & 7 || r->text_len > RULE_MOST || r->builtin_len > RULE_MOST || r->data_len > RULE_MOST || !r->text_len || !r->data_len) return NULL;
    if (r->len != sizeof *r + rule_up(r->text_len) + rule_up(r->builtin_len) + rule_up(r->data_len)) return NULL;
    if (rule_text(r)[r->text_len - 1] || (r->builtin_len && rule_builtin(r)[r->builtin_len - 1])) return NULL;
    return r;
}
static inline bool rule_good(const rule *r) { return r->key == rule_hash(rule_text(r), r->text_len) && r->sum == rule_sum(r + 1, r->len - sizeof *r); }

static inline const rule *rule_find(const uint8_t *f, size_t size, const char *text) {
    size_t n = strlen(text) + 1;
    uint64_t key = rule_hash(text, n);
    const rule *r;
    for (size_t at = 0; (r = rule_at(f, size, at)); at += r->len)
        if (r->key == key && r->text_len == n && !memcmp(rule_text(r), text, n)) return rule_good(r) ? r : NULL;
    return NULL;
}

static inline rule *rule_make(const char *text, const char *builtin, size_t builtin_len, const void *data, size_t data_len, size_t *len) {
    size_t n = strlen(text) + 1;
    *len = sizeof(rule) + rule_up(n) + rule_up(builtin_len) + rule_up(data_len);
    rule *r = (rule *)calloc(1, *len);
    if (!r) return NULL;
    *r = (rule){RULE_MAGIC, (uint32_t)*len, rule_hash(text, n), (uint32_t)n, (uint32_t)builtin_len, (uint32_t)data_len, 0};
    memcpy((char *)rule_text(r), text, n);
    if (builtin_len) memcpy((char *)rule_builtin(r), builtin, builtin_len);
    memcpy((char *)rule_data(r), data, data_len);
    r->sum = rule_sum(r + 1, *len - sizeof *r);
    return r;
}
