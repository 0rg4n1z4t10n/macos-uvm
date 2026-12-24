#include "dns_msg.h"

#include <stdlib.h>
#include <string.h>

enum {
    T_NS = 2, T_MB = 7, T_MG = 8, T_MR = 9, T_MINFO = 14, T_MX = 15, T_RP = 17, T_AFSDB = 18, T_RT = 21,
    T_PX = 26, T_SRV = 33, T_KX = 36, T_DNAME = 39,
    MAX_ALIASES = 16, MAX_RECORDS_BYTES = 256 * 1024,
};

static unsigned get16(const uint8_t *p) { return (unsigned)p[0] << 8 | p[1]; }
static uint32_t get32(const uint8_t *p) { return (uint32_t)get16(p) << 16 | get16(p + 2); }
static void put16(uint8_t *p, unsigned v) { p[0] = (uint8_t)(v >> 8); p[1] = (uint8_t)v; }
static int digit(char c) { return c >= '0' && c <= '9'; }
static uint8_t lower(uint8_t c) { return c >= 'A' && c <= 'Z' ? (uint8_t)(c + 32) : c; }

int dns_name_from_text(const char *s, uint8_t name[DNS_NAME_MAX])
{
    size_t n = 0;
    if (s[0] == '.' && !s[1])
        s++;
    while (*s) {
        size_t start = n++;
        while (*s && *s != '.') {
            unsigned c = (uint8_t)*s++;
            if (c == '\\' && *s) {
                c = (uint8_t)*s++;
                if (digit((char)c) && digit(s[0]) && digit(s[1])) {
                    unsigned v = (c - '0') * 100 + (unsigned)(s[0] - '0') * 10 + (unsigned)(s[1] - '0');
                    if (v <= 255) {
                        c = v;
                        s += 2;
                    }
                }
            }
            if (n - start > 63 || n >= DNS_NAME_MAX - 2)
                return -1;
            name[n++] = (uint8_t)c;
        }
        if (n - start == 1)
            return -1;
        name[start] = (uint8_t)(n - start - 1);
        if (*s == '.')
            s++;
    }
    name[n++] = 0;
    return (int)n;
}

void dns_name_to_text(const uint8_t *p, char text[DNS_TEXT_MAX])
{
    char *o = text;
    if (!*p)
        *o++ = '.';
    while (*p) {
        for (unsigned n = *p++; n; n--) {
            uint8_t c = *p++;
            if (c == '.' || c == '\\') {
                *o++ = '\\';
            } else if (c <= ' ') {
                *o++ = '\\';
                *o++ = '0';
                *o++ = (char)('0' + c / 10);
                c = (uint8_t)('0' + c % 10);
            }
            *o++ = (char)c;
        }
        *o++ = '.';
    }
    *o = 0;
}

size_t dns_name_len(const uint8_t *name)
{
    size_t n = 0;
    while (name[n])
        n += 1u + name[n];
    return n + 1;
}

int dns_name_eq(const uint8_t *a, const uint8_t *b)
{
    size_t n = dns_name_len(a);
    if (n != dns_name_len(b))
        return 0;
    for (size_t i = 0; i < n; i++)
        if (lower(a[i]) != lower(b[i]))
            return 0;
    return 1;
}

int dns_name_join(uint8_t name[DNS_NAME_MAX], const uint8_t *suffix)
{
    size_t n = dns_name_len(name) - 1, m = dns_name_len(suffix);
    if (n + m > DNS_NAME_MAX - 1)
        return -1;
    memcpy(name + n, suffix, m);
    return 0;
}

/* Returns the offset after the name at off, or 0. */
static size_t expand(const uint8_t *msg, size_t len, size_t off, uint8_t out[DNS_NAME_MAX])
{
    size_t n = 0, end = 0;
    for (int jumps = 0; off < len;) {
        unsigned c = msg[off];
        if (c >= 0xc0) {
            if (off + 1 >= len || ++jumps > 64)
                return 0;
            if (!end)
                end = off + 2;
            off = (c & 0x3f) << 8 | msg[off + 1];
            continue;
        }
        if (c > 63 || off + 1 + c > len || n + 1 + c > DNS_NAME_MAX - 1)
            return 0;
        memcpy(out + n, msg + off, 1 + c);
        n += 1 + c;
        off += 1 + c;
        if (!c)
            return end ? end : off;
    }
    return 0;
}

int dns_records_add(struct dns_records *r, const uint8_t *name, int type, int class, uint32_t ttl,
                    const uint8_t *data, size_t len)
{
    size_t nlen = dns_name_len(name), need = r->len + 12 + nlen + len;
    if (len > 0xffff || need > MAX_RECORDS_BYTES)
        return -1;
    if (need > r->cap) {
        size_t cap = need < 256 ? 256 : need * 2;
        uint8_t *p = realloc(r->data, cap);
        if (!p)
            return -1;
        r->data = p;
        r->cap = cap;
    }
    if (!r->len || ttl < r->min_ttl)
        r->min_ttl = ttl;
    uint8_t *p = r->data + r->len;
    put16(p, (unsigned)type);
    put16(p + 2, (unsigned)class);
    put16(p + 4, ttl >> 16);
    put16(p + 6, ttl & 0xffff);
    put16(p + 8, (unsigned)nlen);
    put16(p + 10, (unsigned)len);
    memcpy(p + 12, name, nlen);
    if (len)
        memcpy(p + 12 + nlen, data, len);
    r->len = need;
    return 0;
}

int dns_records_next(const uint8_t *data, size_t len, size_t *off, struct dns_rr *rr)
{
    if (*off >= len)
        return 0;
    const uint8_t *p = data + *off;
    rr->type = (uint16_t)get16(p);
    rr->class = (uint16_t)get16(p + 2);
    rr->ttl = get32(p + 4);
    rr->name_len = (uint16_t)get16(p + 8);
    rr->data_len = (uint16_t)get16(p + 10);
    rr->name = p + 12;
    rr->data = rr->name + rr->name_len;
    *off += 12u + rr->name_len + rr->data_len;
    return 1;
}

size_t dns_build_query(uint8_t buf[DNS_QUERY_MAX], uint16_t id, const uint8_t *name, int type, int class)
{
    size_t n = dns_name_len(name);
    memset(buf, 0, 12);
    put16(buf, id);
    buf[2] = 1; /* recursion desired */
    buf[5] = 1;
    memcpy(buf + 12, name, n);
    put16(buf + 12 + n, (unsigned)type);
    put16(buf + 14 + n, (unsigned)class);
    return 16 + n;
}

int dns_is_response(const uint8_t *msg, size_t len, uint16_t id, const uint8_t *name, int type, int class)
{
    uint8_t q[DNS_NAME_MAX];
    if (len < 12 || get16(msg) != id || (msg[2] & 0xf8) != 0x80)
        return 0;
    if (get16(msg + 4) == 0)
        return dns_rcode(msg) != 0; /* some servers send errors without the question */
    size_t off = expand(msg, len, 12, q);
    return get16(msg + 4) == 1 && off && off + 4 <= len && dns_name_eq(q, name) &&
           get16(msg + off) == (unsigned)type && get16(msg + off + 2) == (unsigned)class;
}

struct raw_rr {
    uint8_t name[DNS_NAME_MAX];
    unsigned type, class;
    uint32_t ttl;
    size_t data, len;
};

static size_t read_rr(const uint8_t *msg, size_t len, size_t off, struct raw_rr *rr)
{
    off = expand(msg, len, off, rr->name);
    if (!off || off + 10 > len)
        return 0;
    rr->type = get16(msg + off);
    rr->class = get16(msg + off + 2);
    rr->ttl = get32(msg + off + 4);
    if (rr->ttl > 0x7fffffff)
        rr->ttl = 0;
    rr->len = get16(msg + off + 8);
    rr->data = off + 10;
    return rr->data + rr->len <= len ? rr->data + rr->len : 0;
}

/* The record types whose data may hold compressed names: fixed bytes, names, fixed bytes. */
static int layout(unsigned type, size_t *before, int *names, size_t *after)
{
    *before = *after = 0;
    *names = 1;
    switch (type) {
    case T_NS: case T_CNAME: case T_MB: case T_MG: case T_MR: case T_PTR: case T_DNAME:
        return 1;
    case T_MINFO: case T_RP:
        *names = 2;
        return 1;
    case T_SOA:
        *names = 2;
        *after = 20;
        return 1;
    case T_MX: case T_AFSDB: case T_RT: case T_KX:
        *before = 2;
        return 1;
    case T_PX:
        *before = 2;
        *names = 2;
        return 1;
    case T_SRV:
        *before = 6;
        return 1;
    }
    return 0;
}

static int add_raw(struct dns_records *out, const uint8_t *msg, size_t len, const struct raw_rr *rr)
{
    uint8_t buf[6 + 2 * DNS_NAME_MAX + 20];
    size_t before, after, n, off = rr->data, end = rr->data + rr->len;
    int names;
    if ((rr->type == T_A && rr->len != 4) || (rr->type == T_AAAA && rr->len != 16))
        return -1;
    if (!layout(rr->type, &before, &names, &after))
        return dns_records_add(out, rr->name, (int)rr->type, (int)rr->class, rr->ttl, msg + off, rr->len);
    if (before + after > rr->len)
        return -1;
    memcpy(buf, msg + off, before);
    n = before;
    off += before;
    while (names--) {
        off = expand(msg, len, off, buf + n);
        if (!off || off + after > end)
            return -1;
        n += dns_name_len(buf + n);
    }
    if (off + after != end)
        return -1;
    memcpy(buf + n, msg + off, after);
    return dns_records_add(out, rr->name, (int)rr->type, (int)rr->class, rr->ttl, buf, n + after);
}

enum dns_status dns_read_answer(const uint8_t *msg, size_t len, uint8_t name[DNS_NAME_MAX], int type,
                                int class, struct dns_records *out, uint32_t *ttl)
{
    unsigned answers = get16(msg + 6), authority = get16(msg + 8);
    uint8_t target[DNS_NAME_MAX];
    struct raw_rr rr, alias;
    size_t start = 12, end;
    int aliases = 0;

    *ttl = 0;
    if (get16(msg + 4)) {
        start = expand(msg, len, 12, target);
        if (!start || (start += 4) > len)
            return DNS_BROKEN;
    }
    for (;;) {
        int found = 0, have_alias = 0;
        size_t off = start;
        for (unsigned i = 0; i < answers; i++) {
            off = read_rr(msg, len, off, &rr);
            if (!off) {
                if (!dns_truncated(msg))
                    return DNS_BROKEN;
                answers = i;
                authority = 0;
                off = start;
                break;
            }
            if (rr.class != (unsigned)class || !dns_name_eq(rr.name, name))
                continue;
            if (rr.type == (unsigned)type || type == T_ANY)
                found |= add_raw(out, msg, len, &rr) == 0;
            else if (rr.type == T_CNAME && !have_alias) {
                alias = rr;
                have_alias = 1;
            }
        }
        end = off;
        if (found)
            return DNS_FOUND;
        if (!have_alias)
            break;
        if (++aliases > MAX_ALIASES || !expand(msg, len, alias.data, target) || add_raw(out, msg, len, &alias))
            return DNS_BROKEN;
        memcpy(name, target, dns_name_len(target));
    }

    for (unsigned i = 0; i < authority && (end = read_rr(msg, len, end, &rr)); i++) {
        if (rr.type == T_SOA && rr.len >= 22) {
            uint32_t minimum = get32(msg + rr.data + rr.len - 4);
            *ttl = rr.ttl < minimum ? rr.ttl : minimum;
            return DNS_NONE;
        }
    }
    return aliases && dns_rcode(msg) == 0 ? DNS_FOLLOW : DNS_NONE;
}
