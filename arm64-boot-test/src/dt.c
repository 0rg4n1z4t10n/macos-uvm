#include "dt.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define PLACEHOLDER 0x80000000u

static size_t pad4(size_t n) { return (n + 3) & ~(size_t)3; }

static dt_node *parse(const uint8_t *b, size_t len, size_t *off, int depth) {
    if (depth > 32 || *off + 8 > len) return NULL;
    uint32_t np, nk;
    memcpy(&np, b + *off, 4);
    memcpy(&nk, b + *off + 4, 4);
    *off += 8;
    if (np > len / 36 || nk > len / 8) return NULL;
    dt_node *n = calloc(1, sizeof *n);
    n->props = calloc(np ? np : 1, sizeof *n->props);
    n->kids = calloc(nk ? nk : 1, sizeof *n->kids);
    for (uint32_t i = 0; i < np; i++) {
        if (*off + 36 > len) goto bad;
        dt_prop *p = &n->props[i];
        memcpy(p->name, b + *off, 32);
        p->name[31] = 0;
        uint32_t l;
        memcpy(&l, b + *off + 32, 4);
        *off += 36;
        p->placeholder = (l & PLACEHOLDER) != 0;
        p->len = l & ~PLACEHOLDER;
        if (p->len > len - *off || pad4(p->len) > len - *off) goto bad;
        p->data = calloc(1, p->len + 1);
        memcpy(p->data, b + *off, p->len);
        *off += pad4(p->len);
        n->nprops++;
    }
    for (uint32_t i = 0; i < nk; i++) {
        dt_node *k = parse(b, len, off, depth + 1);
        if (!k) goto bad;
        n->kids[n->nkids++] = k;
    }
    return n;
bad:
    dt_free(n);
    return NULL;
}

dt_node *dt_parse(const uint8_t *buf, size_t len) {
    size_t off = 0;
    return parse(buf, len, &off, 0);
}

void dt_free(dt_node *n) {
    if (!n) return;
    for (uint32_t i = 0; i < n->nprops; i++) free(n->props[i].data);
    for (uint32_t i = 0; i < n->nkids; i++) dt_free(n->kids[i]);
    free(n->props);
    free(n->kids);
    free(n);
}

size_t dt_size(const dt_node *n) {
    size_t s = 8;
    for (uint32_t i = 0; i < n->nprops; i++) s += 36 + pad4(n->props[i].len);
    for (uint32_t i = 0; i < n->nkids; i++) s += dt_size(n->kids[i]);
    return s;
}

size_t dt_write(const dt_node *n, uint8_t *out) {
    uint8_t *o = out;
    memcpy(o, &n->nprops, 4);
    memcpy(o + 4, &n->nkids, 4);
    o += 8;
    for (uint32_t i = 0; i < n->nprops; i++) {
        const dt_prop *p = &n->props[i];
        memcpy(o, p->name, 32);
        memcpy(o + 32, &p->len, 4);
        memset(o + 36, 0, pad4(p->len));
        memcpy(o + 36, p->data, p->len);
        o += 36 + pad4(p->len);
    }
    for (uint32_t i = 0; i < n->nkids; i++) o += dt_write(n->kids[i], o);
    return (size_t)(o - out);
}

dt_prop *dt_get(const dt_node *n, const char *name) {
    if (!n) return NULL;
    for (uint32_t i = 0; i < n->nprops; i++)
        if (!strcmp(n->props[i].name, name)) return &n->props[i];
    return NULL;
}

const char *dt_name(const dt_node *n) {
    dt_prop *p = dt_get(n, "name");
    return p ? (const char *)p->data : "";
}

dt_node *dt_child(dt_node *n, const char *name) {
    if (!n) return NULL;
    for (uint32_t i = 0; i < n->nkids; i++)
        if (!strcmp(dt_name(n->kids[i]), name)) return n->kids[i];
    return NULL;
}

static dt_node *walk(dt_node *n, const char *path, int create) {
    char tmp[256], *save = NULL;
    snprintf(tmp, sizeof tmp, "%s", path);
    for (char *t = strtok_r(tmp, "/", &save); t && n; t = strtok_r(NULL, "/", &save)) {
        dt_node *k = dt_child(n, t);
        if (!k && create) {
            k = calloc(1, sizeof *k);
            dt_setstr(k, "name", t);
            n->kids = realloc(n->kids, (n->nkids + 1) * sizeof *n->kids);
            n->kids[n->nkids++] = k;
        }
        n = k;
    }
    return n;
}

dt_node *dt_path(dt_node *root, const char *path) { return walk(root, path, 0); }
dt_node *dt_ensure(dt_node *root, const char *path) { return walk(root, path, 1); }

int dt_remove_child(dt_node *n, const char *name) {
    for (uint32_t i = 0; n && i < n->nkids; i++) {
        if (strcmp(dt_name(n->kids[i]), name)) continue;
        dt_free(n->kids[i]);
        memmove(&n->kids[i], &n->kids[i + 1], (n->nkids - i - 1) * sizeof *n->kids);
        n->nkids--;
        return 1;
    }
    return 0;
}

void dt_set(dt_node *n, const char *name, const void *data, uint32_t len) {
    if (!n) return;
    dt_prop *p = dt_get(n, name);
    if (!p) {
        n->props = realloc(n->props, (n->nprops + 1) * sizeof *n->props);
        p = &n->props[n->nprops++];
        memset(p, 0, sizeof *p);
        snprintf(p->name, sizeof p->name, "%s", name);
    }
    uint8_t *copy = calloc(1, len + 1);
    memcpy(copy, data, len);
    free(p->data);
    p->data = copy;
    p->len = len;
    p->placeholder = 0;
}

void dt_set32(dt_node *n, const char *name, uint32_t v) { dt_set(n, name, &v, 4); }
void dt_set64(dt_node *n, const char *name, uint64_t v) { dt_set(n, name, &v, 8); }
void dt_setstr(dt_node *n, const char *name, const char *s) { dt_set(n, name, s, (uint32_t)strlen(s) + 1); }
void dt_setrange(dt_node *n, const char *name, uint64_t addr, uint64_t size) {
    uint64_t r[2] = {addr, size};
    dt_set(n, name, r, sizeof r);
}

int dt_remove(dt_node *n, const char *name) {
    dt_prop *p = dt_get(n, name);
    if (!p) return 0;
    free(p->data);
    size_t i = (size_t)(p - n->props);
    memmove(p, p + 1, (n->nprops - i - 1) * sizeof *p);
    n->nprops--;
    return 1;
}

int dt_remove_everywhere(dt_node *n, const char *name) {
    int gone = dt_remove(n, name);
    for (uint32_t i = 0; i < n->nkids; i++) gone += dt_remove_everywhere(n->kids[i], name);
    return gone;
}

/* A placeholder's value names where the firmware finds the data, for example
   "syscfg/SrNm/20,zeroes/20". Only "zeroes/<hex length>" can be served here. */
void dt_resolve_placeholders(dt_node *n) {
    for (uint32_t i = 0; i < n->nprops;) {
        dt_prop *p = &n->props[i];
        if (p->placeholder) {
            char *z = strstr((char *)p->data, "zeroes/");
            unsigned long len = z ? strtoul(z + 7, NULL, 16) : 0;
            if (!z || len > 0x1000) {
                char name[32];
                memcpy(name, p->name, 32);
                dt_remove(n, name);
                continue;
            }
            free(p->data);
            p->data = calloc(1, len + 1);
            p->len = (uint32_t)len;
            p->placeholder = 0;
        }
        i++;
    }
    for (uint32_t i = 0; i < n->nkids; i++) dt_resolve_placeholders(n->kids[i]);
}

void dt_dump_shape(const dt_node *n, int depth) {
    printf("%*s%s:", depth * 2, "", dt_name(n));
    for (uint32_t i = 0; i < n->nprops; i++)
        printf(" %s[%u%s]", n->props[i].name, n->props[i].len, n->props[i].placeholder ? "?" : "");
    printf("\n");
    for (uint32_t i = 0; i < n->nkids; i++) dt_dump_shape(n->kids[i], depth + 1);
}
