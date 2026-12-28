#include "lift.h"
#include <setjmp.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#define sha256(p, n, out) CC_SHA256(p, (CC_LONG)(n), out)
#else
#include <openssl/sha.h>
#define sha256(p, n, out) SHA256(p, n, out)
#endif

#define PAGE 0x4000ull
#define UP(v, to) (((v) + (to) - 1) & ~((uint64_t)(to) - 1))

typedef struct { uint64_t va, size, file, slide_at, slide_size; uint32_t prot; } mapping;
typedef struct { char seg[17], name[17]; uint64_t was, now, size; uint32_t align, flags; } sect;
typedef struct { char seg[17]; uint64_t was, now, size, held; uint32_t prot; uint8_t *data; } part;
typedef struct { uint64_t was, now, size; } own_text;
typedef struct { uint64_t was, size; } range;
typedef struct { const char *name; int ordinal; bool weak; uint64_t va; } import;
typedef struct image { uint64_t va; char path[256]; uint8_t *cmds; uint32_t n; uint64_t trie; uint32_t trie_size; uint8_t *names; } image;
typedef struct { uint64_t at; uint32_t kind, import; uint64_t to, meta; } fixup;

typedef struct {
    cache_reader read;
    void *ctx;
    char *why;
    jmp_buf out;
    mapping maps[8];
    uint32_t map_count, image_count;
    uint8_t *image_list;
    image images[128], paths;
    int loaded;
    image *self;
    part parts[8];
    int part_count;
    range own[16];
    int own_count;
    sect sects[64];
    int sect_count;
    uint8_t *strings;
    size_t strings_size, strings_room;
    uint64_t strings_now;
    own_text *moved;
    int moved_count;
    import *imports;
    int import_count;
    fixup *fixups;
    int fixup_count;
    char (*needs)[256];
    int need_count;
    struct { int selectors, lists, methods, types, protocols, texts, unwind, binds, rebases; } did;
} job;

static void fail(job *j, const char *form, ...) {
    va_list a;
    va_start(a, form);
    vsnprintf(j->why, 200, form, a);
    va_end(a);
    longjmp(j->out, 1);
}

static void *room(job *j, size_t n) {
    void *p = calloc(1, n ? n : 1);
    if (!p) fail(j, "no memory");
    return p;
}

static uint32_t u32(const void *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint64_t u64(const void *p) { uint64_t v; memcpy(&v, p, 8); return v; }
static void w32(void *p, uint32_t v) { memcpy(p, &v, 4); }
static void w64(void *p, uint64_t v) { memcpy(p, &v, 8); }

static void at_file(job *j, uint64_t at, void *to, size_t n) {
    if (n && !j->read(j->ctx, at, to, n)) fail(j, "the cache ends early");
}

static mapping *mapped(job *j, uint64_t va) {
    for (uint32_t i = 0; i < j->map_count; i++)
        if (va >= j->maps[i].va && va - j->maps[i].va < j->maps[i].size) return j->maps + i;
    return NULL;
}

static void at_va(job *j, uint64_t va, void *to, size_t n) {
    mapping *m = mapped(j, va);
    if (!m || n > m->size - (va - m->va)) fail(j, "an address outside the cache");
    at_file(j, m->file + (va - m->va), to, n);
}

static size_t text_at(job *j, uint64_t va, char *to, size_t limit) {
    mapping *m = mapped(j, va);
    if (!m) fail(j, "a text outside the cache");
    for (size_t n = 0; n < limit; n += 64) {
        size_t some = limit - n < 64 ? limit - n : 64;
        if (some > m->size - (va + n - m->va)) some = (size_t)(m->size - (va + n - m->va));
        at_va(j, va + n, to + n, some);
        char *end = memchr(to + n, 0, some);
        if (end) return (size_t)(end - to);
        if (some < 64) break;
    }
    fail(j, "a text without an end");
    return 0;
}

static uint64_t uleb(const uint8_t **p, const uint8_t *end) {
    uint64_t v = 0;
    for (int s = 0; *p < end; s += 7) {
        uint8_t b = *(*p)++;
        if (s < 64) v |= (uint64_t)(b & 0x7F) << s;
        if (!(b & 0x80)) break;
    }
    return v;
}

static const uint8_t *found(image *m, const char *name);

static image *load(job *j, const char *path) {
    for (int i = 0; i < j->loaded; i++)
        if (!strcmp(j->images[i].path, path)) return j->images + i;
    const uint8_t *p = found(&j->paths, path);
    uint64_t i = p ? uleb(&p, j->paths.names + j->paths.trie_size) : ~0ull;
    if (i >= j->image_count) return NULL;
    if (j->loaded == 128 || strlen(path) >= sizeof j->images->path) fail(j, "too many libraries");
    image *m = j->images + j->loaded++;
    *m = (image){.va = u64(j->image_list + 32 * i)};
    strcpy(m->path, path);
    uint8_t head[32];
    at_va(j, m->va, head, 32);
    m->n = u32(head + 16);
    uint32_t size = u32(head + 20), q = 0;
    if (u32(head) != 0xFEEDFACF || size > 1 << 20) fail(j, "%s has no usable head", path);
    m->cmds = room(j, size);
    at_va(j, m->va + 32, m->cmds, size);
    for (uint32_t c = 0; c < m->n; c++) {
        const uint8_t *k = m->cmds + q;
        if (q + 8 > size || u32(k + 4) < 8 || u32(k + 4) > size - q) fail(j, "%s has a broken head", path);
        if (u32(k) == 0x80000033) m->trie = u32(k + 8), m->trie_size = u32(k + 12);
        if ((u32(k) | 0x80000000) == 0x80000022) m->trie = u32(k + 40), m->trie_size = u32(k + 44);
        q += u32(k + 4);
    }
    m->names = room(j, m->trie_size);
    at_file(j, m->trie, m->names, m->trie_size);
    return m;
}

static const char *needed(image *m, int ordinal, bool passed_on) {
    int n = 0;
    uint32_t q = 0;
    for (uint32_t c = 0; c < m->n; c++) {
        const uint8_t *k = m->cmds + q;
        uint32_t id = u32(k);
        if (id == 0xC || id == 0x80000018 || id == 0x8000001F || id == 0x80000023)
            if ((!passed_on || id == 0x8000001F) && ++n == ordinal) return (const char *)k + u32(k + 8);
        q += u32(k + 4);
    }
    return NULL;
}

static const uint8_t *found(image *m, const char *name) {
    const uint8_t *base = m->names, *end = base + m->trie_size, *p = base;
    while (p && p < end) {
        uint64_t term = uleb(&p, end);
        if (!*name) return term ? p : NULL;
        p += term;
        if (p >= end) return NULL;
        uint32_t kids = *p++;
        const uint8_t *next = NULL;
        while (kids--) {
            size_t n = strnlen((const char *)p, (size_t)(end - p));
            bool same = !strncmp((const char *)p, name, n);
            p += n + 1;
            uint64_t to = uleb(&p, end);
            if (same && to < m->trie_size) { next = base + to, name += n; break; }
        }
        p = next;
    }
    return NULL;
}

static uint64_t address(job *j, image *m, const char *name, int depth) {
    if (!m || depth > 8) return 0;
    const uint8_t *p = found(m, name), *end = m->names + m->trie_size;
    if (p) {
        uint64_t flags = uleb(&p, end), v = uleb(&p, end);
        if (!(flags & 8)) return (flags & 3) == 2 ? v : m->va + v;
        const char *other = *p ? (const char *)p : name, *from = needed(m, (int)v, false);
        return from ? address(j, load(j, from), other, depth + 1) : 0;
    }
    const char *from;
    for (int i = 1; (from = needed(m, i, true)); i++) {
        uint64_t va = address(j, load(j, from), name, depth + 1);
        if (va) return va;
    }
    return 0;
}

static uint64_t place(job *j, uint64_t was) {
    for (int i = 0; i < j->part_count; i++)
        if (was >= j->parts[i].was && was - j->parts[i].was < j->parts[i].held) return j->parts[i].now + (was - j->parts[i].was);
    return ~0ull;
}

static uint64_t now(job *j, uint64_t was) {
    for (int i = 0; i < j->own_count; i++)
        if (was >= j->own[i].was && was - j->own[i].was <= j->own[i].size) return place(j, was);
    return ~0ull;
}

/* The library's own list of names says where each one is, counted from the head. In the cache its data lies far away from its code, here right behind it, so each place is written anew in the same number of bytes. */
static void move_names(job *j, uint64_t head) {
    image *m = j->self;
    const uint8_t *end = m->names + m->trie_size;
    uint32_t *todo = room(j, 4 * (size_t)(m->trie_size + 1));
    size_t count = 1;
    while (count) {
        const uint8_t *p = m->names + todo[--count];
        uint64_t term = uleb(&p, end);
        if (term > (uint64_t)(end - p)) fail(j, "a name outside the list");
        const uint8_t *q = p;
        uint64_t flags = term ? uleb(&q, end) : 8;
        if (!(flags & 8) && (flags & 3) != 2)
            for (int k = 0; k < (flags & 0x10 ? 2 : 1); k++) {
                uint8_t *at = (uint8_t *)q;
                uint64_t to = place(j, m->va + uleb(&q, end));
                if (to == ~0ull) fail(j, "a name for a place outside the library");
                to -= head;
                for (; at < q; at++, to >>= 7) *at = (uint8_t)((to & 0x7F) | (at + 1 < q ? 0x80 : 0));
                if (to) fail(j, "no room for a name's place");
            }
        p += term;
        if (p >= end) fail(j, "a name outside the list");
        for (uint32_t kids = *p++; kids; kids--) {
            p += strnlen((const char *)p, (size_t)(end - p)) + 1;
            uint64_t to = uleb(&p, end);
            if (to >= m->trie_size || count >= m->trie_size) fail(j, "a name outside the list");
            todo[count++] = (uint32_t)to;
        }
    }
    free(todo);
}

static uint8_t *bytes(job *j, uint64_t at, size_t n) {
    for (int i = 0; i < j->part_count; i++)
        if (at >= j->parts[i].now && at - j->parts[i].now + n <= j->parts[i].size) return j->parts[i].data + (at - j->parts[i].now);
    fail(j, "a place outside the library");
    return NULL;
}

static sect *section(job *j, const char *name) {
    for (int i = 0; i < j->sect_count; i++)
        if (!strcmp(j->sects[i].name, name)) return j->sects + i;
    return NULL;
}

static uint64_t own_copy(job *j, uint64_t was) {
    for (int i = 0; i < j->moved_count; i++)
        if (j->moved[i].was == was) return j->moved[i].now;
    char text[0x4000];
    mapping *m = mapped(j, was);
    if (!m || !(m->prot & 4)) fail(j, "a pointer to something unknown");
    size_t n = text_at(j, was, text, sizeof text);
    for (size_t i = 0; i < n; i++)
        if ((uint8_t)text[i] < 9 || (uint8_t)text[i] >= 0x7F) fail(j, "a pointer to something that isn't a text");
    if (j->strings_size + n + 1 > j->strings_room) fail(j, "too many texts");
    if (!(j->moved_count & 255)) {
        own_text *more = realloc(j->moved, (size_t)(j->moved_count + 256) * sizeof *more);
        if (!more) fail(j, "no memory");
        j->moved = more;
    }
    memcpy(j->strings + j->strings_size, text, n + 1);
    j->moved[j->moved_count++] = (own_text){was, j->strings_now + j->strings_size, n + 1};
    j->strings_size += n + 1, j->did.texts++;
    return j->moved[j->moved_count - 1].now;
}

static void take_head(job *j) {
    uint32_t q = 0;
    for (uint32_t c = 0; c < j->self->n; c++) {
        const uint8_t *k = j->self->cmds + q;
        q += u32(k + 4);
        if (u32(k) != 0x19 || !memcmp(k + 8, "__LINKEDIT", 11)) continue;
        uint64_t va = u64(k + 24), size = u64(k + 32);
        if (!size) continue;
        if (j->own_count == 16) fail(j, "too many segments");
        j->own[j->own_count++] = (range){va, size};
        uint64_t from = j->part_count ? va & ~(PAGE - 1) : va, to = UP(va + size, PAGE);
        part *p = NULL;
        for (int i = 1; i < j->part_count && !p; i++)
            if (from < j->parts[i].was + j->parts[i].held && j->parts[i].was < to) p = j->parts + i;
        if (!p) {
            if (j->part_count == 8) fail(j, "too many segments");
            p = j->parts + j->part_count++;
            *p = (part){.was = from, .held = to - from, .prot = u32(k + 60)};
            memcpy(p->seg, k + 8, 16);
        } else {
            uint64_t end = p->was + p->held;
            p->was = from < p->was ? from : p->was;
            p->held = (to > end ? to : end) - p->was;
        }
        p->size = p->held;
        for (uint32_t i = 0; i < u32(k + 64); i++) {
            const uint8_t *s = k + 72 + 80 * i;
            if (j->sect_count == 64) fail(j, "too many sections");
            sect *t = j->sects + j->sect_count++;
            *t = (sect){.was = u64(s + 32), .size = u64(s + 40), .align = u32(s + 52), .flags = u32(s + 64)};
            memcpy(t->name, s, 16), memcpy(t->seg, p->seg, 16);
        }
    }
    if (!j->part_count || strcmp(j->parts[0].seg, "__TEXT")) fail(j, "the library doesn't begin with its code");
}

static int order(const part *p) {
    const char *names[] = {"__TEXT", "__DATA_CONST", "__AUTH_CONST", "__DATA", "__DATA_DIRTY", "__AUTH"};
    for (int i = 0; i < 6; i++)
        if (!strcmp(p->seg, names[i])) return i;
    return 9;
}

static int by_order(const void *a, const void *b) { return order(a) - order(b); }
static int by_place(const void *a, const void *b) {
    const sect *x = a, *y = b;
    return x->now < y->now ? -1 : x->now > y->now;
}

static void lay_out(job *j) {
    part *t = j->parts;
    uint64_t end = 0;
    for (int i = 0; i < j->sect_count; i++)
        if (!strcmp(j->sects[i].seg, "__TEXT") && j->sects[i].was + j->sects[i].size > end) end = j->sects[i].was + j->sects[i].size;
    j->strings_room = 0x80000;
    j->strings_now = UP(end - t->was, 16);
    t->size = UP(j->strings_now + j->strings_room, PAGE);
    qsort(j->parts, (size_t)j->part_count, sizeof *j->parts, by_order);
    uint64_t at = 0;
    for (int i = 0; i < j->part_count; i++) {
        part *p = j->parts + i;
        p->now = at, at += p->size;
        p->data = room(j, p->size);
    }
    j->strings = j->parts[0].data + j->strings_now;
    for (int i = 0; i < j->sect_count; i++) {
        sect *s = j->sects + i;
        bool empty_text = !s->size && !strcmp(s->seg, "__TEXT");
        s->now = empty_text ? j->strings_now : now(j, s->was);
        if (s->now == ~0ull) fail(j, "a section outside its segment");
        if (s->size && (s->flags & 0xFF) != 1) at_va(j, s->was, bytes(j, s->now, s->size), s->size);
    }
}

static void take_imports(job *j) {
    const uint8_t *symbols = NULL, *dynamic = NULL;
    uint32_t q = 0;
    for (uint32_t c = 0; c < j->self->n; c++) {
        const uint8_t *k = j->self->cmds + q;
        if (u32(k) == 2) symbols = k;
        if (u32(k) == 0xB) dynamic = k;
        q += u32(k + 4);
    }
    if (!symbols || !dynamic) fail(j, "no symbols");
    uint32_t first = u32(dynamic + 24), n = u32(dynamic + 28);
    j->imports = room(j, (n + 1) * sizeof *j->imports);
    j->import_count = (int)n;
    for (uint32_t i = 0; i < n; i++) {
        uint8_t e[16];
        char text[1024];
        at_file(j, u32(symbols + 8) + 16ull * (first + i), e, 16);
        for (size_t have = 0;; have += 64) {
            if (have + 64 > sizeof text) fail(j, "a symbol's name is too long");
            at_file(j, (uint64_t)u32(symbols + 16) + u32(e) + have, text + have, 64);
            if (memchr(text + have, 0, 64)) break;
        }
        import *m = j->imports + i;
        size_t size = strlen(text) + 1;
        char *name = room(j, size);
        memcpy(name, text, size);
        uint16_t desc = (uint16_t)(e[6] | e[7] << 8);
        *m = (import){.name = name, .ordinal = desc >> 8, .weak = desc & 0x40};
        const char *from = m->ordinal && m->ordinal < 0xFD ? needed(j->self, m->ordinal, false) : NULL;
        if (from) m->va = address(j, load(j, from), name, 0);
        for (int o = 1; !m->va && (from = needed(j->self, o, false)); o++)
            if ((m->va = address(j, load(j, from), name, 0))) m->ordinal = o;
        if (!m->va) fail(j, "%.80s isn't in the libraries it names", name);
    }
}

static int named(job *j, uint64_t va, uint64_t *beyond) {
    *beyond = 0;
    for (int i = 0; i < j->import_count; i++)
        if (j->imports[i].va == va) return i;
    *beyond = 16;
    for (int i = 0; i < j->import_count; i++)
        if (j->imports[i].va + 16 == va && !strncmp(j->imports[i].name, "__ZTV", 5)) return i;
    return -1;
}

static uint64_t own_protocol(job *j, uint64_t shared) {
    uint8_t p[96];
    char want[512], have[512];
    at_va(j, shared, p, 96);
    mapping *w = mapped(j, u64(p + 8) & 0x7FFFFFFFFFF);
    if (!w || !(w->prot & 4)) return 0;
    text_at(j, u64(p + 8) & 0x7FFFFFFFFFF, want, sizeof want);
    for (int i = 0; i < j->sect_count; i++) {
        sect *s = j->sects + i;
        if (strcmp(s->name, "__data")) continue;
        for (uint64_t a = 0; a + 96 <= s->size; a += 8) {
            const uint8_t *d = bytes(j, s->now + a, 96);
            uint64_t name = u64(d + 8) & 0x7FFFFFFFFFF;
            uint32_t size = u32(d + 64);
            mapping *m = mapped(j, name);
            if (!m || !(m->prot & 4) || size < 72 || size > 96 || size & 7) continue;
            text_at(j, name, have, sizeof have);
            if (!strcmp(want, have)) return s->now + a;
        }
    }
    return 0;
}

static void add(job *j, fixup f) {
    if (!(j->fixup_count & 4095)) {
        fixup *more = realloc(j->fixups, (size_t)(j->fixup_count + 4096) * sizeof *more);
        if (!more) fail(j, "no memory");
        j->fixups = more;
    }
    j->fixups[j->fixup_count++] = f;
}

enum { PLAIN, SIGNED, NAMED, NAMED_SIGNED };

static void pointer(job *j, uint64_t at, uint64_t v, uint64_t add_to_signed) {
    bool is_signed = v >> 63;
    uint64_t high = 0, to, meta = 0;
    if (is_signed) to = (v & 0xFFFFFFFF) + add_to_signed, meta = v >> 32 & 0x7FFFF;
    else to = v & 0x7FFFFFFFFFF, high = v >> 43 & 0xFF;
    uint64_t own = now(j, to);
    if (own == ~0ull) {
        uint64_t beyond;
        int k = named(j, to, &beyond);
        if (k >= 0) {
            if (high) fail(j, "a pointer with a tag to another library");
            add(j, (fixup){at, is_signed ? NAMED_SIGNED : NAMED, (uint32_t)k, beyond, meta}), j->did.binds++;
            return;
        }
        mapping *m = mapped(j, to);
        if (!m) fail(j, "a pointer out of the cache");
        if (m->prot & 4) own = own_copy(j, to);
        else if ((own = own_protocol(j, to))) j->did.protocols++;
        else fail(j, "a pointer to another library's data without a name, at 0x%llx to 0x%llx", (unsigned long long)at, (unsigned long long)to);
    }
    add(j, (fixup){at, is_signed ? SIGNED : PLAIN, 0, own, is_signed ? meta : high}), j->did.rebases++;
}

static void take_pointers(job *j) {
    for (int i = 0; i < j->sect_count; i++) {
        sect *s = j->sects + i;
        mapping *m = s->size && strcmp(s->seg, "__TEXT") ? mapped(j, s->was) : NULL;
        if (!m || (s->flags & 0xFF) == 1) continue;
        if (!m->slide_size) fail(j, "data without a list of its pointers");
        uint8_t head[24];
        at_file(j, m->slide_at, head, 24);
        if (u32(head) != 3) fail(j, "an unknown list of pointers");
        uint32_t size = u32(head + 4);
        for (uint64_t page = (s->was - m->va) / size; page * size + m->va < s->was + s->size; page++) {
            uint8_t first[2], word[8];
            at_file(j, m->slide_at + 24 + 2 * page, first, 2);
            uint64_t at = (uint64_t)(first[0] | first[1] << 8);
            if (at == 0xFFFF) continue;
            for (uint64_t step = 1; step;) {
                uint64_t va = m->va + page * size + at;
                at_va(j, va, word, 8);
                uint64_t v = u64(word);
                if (va >= s->was && va < s->was + s->size) pointer(j, now(j, va), v, u64(head + 16));
                step = v >> 51 & 0x7FF, at += 8 * step;
            }
        }
    }
}

static fixup *fixup_at(job *j, uint64_t at) {
    for (int i = 0; i < j->fixup_count; i++)
        if (j->fixups[i].at == at) return j->fixups + i;
    return NULL;
}

static uint64_t reference(job *j, uint64_t text) {
    sect *s = section(j, "__objc_selrefs");
    for (uint64_t a = 0; s && a < s->size; a += 8) {
        fixup *f = fixup_at(j, s->now + a);
        if (f && f->kind == PLAIN && f->to == text) return s->now + a;
    }
    return 0;
}

static uint64_t copied(job *j, uint64_t was) {
    for (int i = 0; i < j->moved_count; i++)
        if (j->moved[i].was == was) return j->moved[i].now;
    return 0;
}

static uint32_t to_page(uint32_t ins, uint64_t pc, uint64_t to) {
    uint64_t d = ((to >> 12) - (pc >> 12)) & 0x1FFFFF;
    return (ins & 0x9F00001F) | (uint32_t)(d & 3) << 29 | (uint32_t)(d >> 2) << 5;
}

static void take_code(job *j) {
    for (int i = 0; i < j->sect_count; i++) {
        sect *s = j->sects + i;
        if (!(s->flags & 0x80000400)) continue;
        uint8_t *code = bytes(j, s->now, s->size);
        size_t n = s->size / 4;
        uint8_t *done = room(j, n);
        for (size_t k = 0; k < n; k++) {
            uint32_t w = u32(code + 4 * k);
            uint64_t was = s->was + 4 * k, pc = s->now + 4 * k;
            if ((w & 0x7C000000) == 0x14000000) {
                uint64_t to = was + (uint64_t)((int64_t)((uint64_t)(w & 0x3FFFFFF) << 38) >> 36);
                if (now(j, to) == ~0ull) fail(j, "a call that leaves the library");
            }
            if ((w & 0x9F000000) != 0x90000000) continue;
            int64_t delta = (int64_t)((uint64_t)((w >> 5 & 0x7FFFF) << 2 | (w >> 29 & 3)) << 43) >> 31;
            uint64_t page = (was & ~0xFFFull) + (uint64_t)delta, own = place(j, page);
            if (own != ~0ull) {
                w32(code + 4 * k, to_page(w, pc, own));
                continue;
            }
            uint32_t reg = w & 31;
            uint64_t slot = 0;
            for (size_t u = k + 1; u < n && u < k + 2048; u++) {
                uint32_t x = u32(code + 4 * u);
                if ((x & 0x9F00001F) == (0x90000000 | reg)) break;
                if ((x & 0xFFC00000) != 0x91000000 || (x >> 5 & 31) != reg) continue;
                uint64_t text = copied(j, page + (x >> 10 & 0xFFF)), ref = text ? reference(j, text) : 0;
                if (!ref || (slot && ref >> 12 != slot >> 12)) break;
                if (done[u]) fail(j, "one selector load, two pages");
                slot = ref, done[u] = 1;
                w32(code + 4 * u, 0xF9400000 | (uint32_t)(ref & 0xFFF) / 8 << 10 | (x & 0x3FF));
                j->did.selectors++;
                if ((x & 31) == reg) break;
            }
            if (!slot) fail(j, "code that points out of the library, at 0x%llx", (unsigned long long)pc);
            w32(code + 4 * k, to_page(w, pc, slot));
        }
        free(done);
    }
}

static void own_selectors_first(job *j) {
    sect *s = section(j, "__objc_methlist");
    if (!s) return;
    for (uint64_t a = 0; a + 8 <= s->size;) {
        uint8_t *list = bytes(j, s->now + a, 8);
        uint32_t flags = u32(list), count = u32(list + 4);
        if (!flags && !count) { a += 8; continue; }
        if (!(flags & 0x80000000) || (flags & 0xFFFC) != 12 || 8 + 12ull * count > s->size - a) fail(j, "an unknown list of methods");
        bool direct = flags & 0x40000000;
        for (uint32_t i = 0; i < count; i++) {
            uint64_t e = a + 8 + 12 * i;
            uint8_t *p = bytes(j, s->now + e, 12);
            uint64_t name = s->was + e + (uint64_t)(int64_t)(int32_t)u32(p), type = s->was + e + 4 + (uint64_t)(int64_t)(int32_t)u32(p + 4);
            uint64_t ref = now(j, name);
            if (direct) {
                uint64_t text = copied(j, name);
                ref = text ? reference(j, text) : 0;
                if (!ref) fail(j, "a method's name without a reference");
            } else if (ref == ~0ull) fail(j, "a method's name outside the library");
            w32(p, (uint32_t)(ref - (s->now + e)));
            uint64_t own = now(j, type);
            if (own == ~0ull) own = own_copy(j, type), j->did.types++;
            w32(p + 4, (uint32_t)(own - (s->now + e + 4)));
            j->did.methods++;
        }
        w32(list, flags & 0xBFFFFFFC);
        j->did.lists++;
        a = UP(a + 8 + 12ull * count, 8);
    }
}

static void take_objc(job *j) {
    own_selectors_first(j);
    sect *info = section(j, "__objc_imageinfo"), *protocols = section(j, "__objc_protolist");
    if (info) w32(bytes(j, info->now, 8) + 4, u32(bytes(j, info->now, 8) + 4) & ~0x88u);
    for (uint64_t a = 0; protocols && a < protocols->size; a += 8) {
        fixup *f = fixup_at(j, protocols->now + a);
        if (!f || f->kind != PLAIN) fail(j, "an unknown protocol");
        uint8_t *p = bytes(j, f->to, 96);
        w32(p + 68, u32(p + 68) & 0x1FFFFFFF);
        fixup *kind = fixup_at(j, f->to);
        if (kind) kind->at = ~0ull;
        w64(p, 0);
    }
    for (int i = 0; i < j->fixup_count; i++) {
        fixup *f = j->fixups + i;
        if (f->kind != PLAIN) continue;
        sect *in = NULL;
        for (int s = 0; s < j->sect_count && !in; s++)
            if (f->to >= j->sects[s].now && f->to < j->sects[s].now + j->sects[s].size) in = j->sects + s;
        if (!in || strcmp(in->name, "__objc_const") || f->to + 8 > in->now + in->size) continue;
        uint8_t *l = bytes(j, f->to, 8);
        if ((u32(l) & ~3u) == 24 && u32(l) & 3 && u32(l + 4)) w32(l, 24), j->did.lists++;
    }
}

static void take_unwind(job *j) {
    sect *u = section(j, "__unwind_info");
    if (u) {
        uint8_t *p = bytes(j, u->now, u->size);
        uint32_t at = u32(p + 12), n = u32(p + 16);
        if (u32(p) != 1 || at + 4ull * n > u->size) fail(j, "an unknown list for unwinding");
        for (uint32_t i = 0; i < n; i++) {
            uint64_t to = now(j, j->self->va + u32(p + at + 4 * i));
            if (to == ~0ull) fail(j, "unwinding that leaves the library");
            w32(p + at + 4 * i, (uint32_t)to), j->did.unwind++;
        }
    }
    for (int i = 0; i < 2; i++) {
        sect *s = section(j, i ? "__eh_frame" : "__gcc_except_tab");
        if (!s) continue;
        uint8_t *p = bytes(j, s->now, s->size);
        for (uint64_t a = 0; a + 4 <= s->size; a++) {
            uint64_t to = s->was + a + (uint64_t)(int64_t)(int32_t)u32(p + a);
            for (int k = 0; k < j->sect_count; k++) {
                sect *g = j->sects + k;
                if (strcmp(g->name, "__got") || to < g->was || to >= g->was + g->size || (to - g->was) & 7) continue;
                w32(p + a, (uint32_t)(g->now + (to - g->was) - (s->now + a)));
                j->did.unwind++, a += 3;
                break;
            }
        }
    }
}

static int by_at(const void *a, const void *b) {
    const fixup *x = a, *y = b;
    return x->at < y->at ? -1 : x->at > y->at;
}

typedef struct { uint8_t *p; size_t n, room; } buffer;

static void put(job *j, buffer *b, const void *p, size_t n) {
    if (b->n + n > b->room) {
        b->room = (b->n + n) * 2;
        uint8_t *more = realloc(b->p, b->room);
        if (!more) fail(j, "no memory");
        b->p = more;
    }
    if (p) memcpy(b->p + b->n, p, n);
    else memset(b->p + b->n, 0, n);
    b->n += n;
}

static void put32(job *j, buffer *b, uint32_t v) { put(j, b, &v, 4); }
static void put64(job *j, buffer *b, uint64_t v) { put(j, b, &v, 8); }

static buffer write_pointers(job *j) {
    qsort(j->fixups, (size_t)j->fixup_count, sizeof *j->fixups, by_at);
    while (j->fixup_count && j->fixups[j->fixup_count - 1].at == ~0ull) j->fixup_count--;
    buffer b = {0}, names = {0};
    uint32_t parts = (uint32_t)j->part_count + 1;
    struct { uint32_t import; uint64_t beyond; } *list = room(j, ((size_t)j->fixup_count + 1) * sizeof *list);
    int used = 0;
    for (int i = 0; i < j->fixup_count; i++) {
        fixup *x = j->fixups + i;
        if (x->kind < NAMED) continue;
        int k = 0;
        while (k < used && (list[k].import != x->import || list[k].beyond != x->to)) k++;
        if (k == used) list[used].import = x->import, list[used++].beyond = x->to;
        x->import = (uint32_t)k;
    }
    put(j, &b, NULL, 32);
    put32(j, &b, parts);
    put(j, &b, NULL, 4 * parts);
    put(j, &b, NULL, -b.n & 7);
    int f = 0;
    for (int i = 0; i < j->part_count; i++) {
        part *p = j->parts + i;
        while (f < j->fixup_count && j->fixups[f].at < p->now) fail(j, "a pointer out of order");
        if (f == j->fixup_count || j->fixups[f].at >= p->now + p->size) continue;
        uint32_t pages = (uint32_t)(p->size / PAGE), size = 22 + 2 * pages;
        w32(b.p + 36 + 4 * i, (uint32_t)b.n - 32);
        put32(j, &b, size);
        put(j, &b, (uint16_t[]){(uint16_t)PAGE, 1}, 4);
        put64(j, &b, p->now);
        put32(j, &b, 0);
        put(j, &b, &(uint16_t){(uint16_t)pages}, 2);
        for (uint32_t g = 0; g < pages; g++) {
            uint64_t end = p->now + (g + 1) * PAGE;
            uint16_t first = 0xFFFF;
            if (f < j->fixup_count && j->fixups[f].at < end) first = (uint16_t)(j->fixups[f].at & (PAGE - 1));
            put(j, &b, &first, 2);
            for (; f < j->fixup_count && j->fixups[f].at < end; f++) {
                fixup *x = j->fixups + f;
                if (x->at & 7) fail(j, "a pointer at an odd place");
                uint64_t next = f + 1 < j->fixup_count && x[1].at < end ? (x[1].at - x->at) / 8 : 0, v = next << 51;
                if (x->kind == PLAIN) v |= x->to | x->meta << 43;
                if (x->kind == SIGNED) v |= 1ull << 63 | x->meta << 32 | x->to;
                if (x->kind >= NAMED) v |= 1ull << 62 | x->import;
                if (x->kind == NAMED_SIGNED) v |= 1ull << 63 | x->meta << 32;
                w64(bytes(j, x->at, 8), v);
            }
        }
        put(j, &b, NULL, -b.n & 7);
    }
    uint32_t imports = (uint32_t)b.n;
    put(j, &names, "", 1);
    for (int i = 0; i < used; i++) {
        import *m = j->imports + list[i].import;
        if (m->ordinal > 120) fail(j, "too many libraries to name");
        put32(j, &b, (uint32_t)m->ordinal | (uint32_t)m->weak << 8 | (uint32_t)names.n << 9), put32(j, &b, (uint32_t)list[i].beyond);
        put(j, &names, m->name, strlen(m->name) + 1);
    }
    uint32_t texts = (uint32_t)b.n;
    put(j, &b, names.p, names.n);
    put(j, &b, NULL, -b.n & 7);
    uint32_t head[] = {0, 32, imports, texts, (uint32_t)used, 2, 0, 0};
    memcpy(b.p, head, sizeof head);
    free(names.p), free(list);
    return b;
}

static void be(uint8_t *p, uint32_t v) { p[0] = (uint8_t)(v >> 24), p[1] = (uint8_t)(v >> 16), p[2] = (uint8_t)(v >> 8), p[3] = (uint8_t)v; }

static void write_file(job *j, const char *out, uint8_t hash[20]) {
    part *text = j->parts;
    sect *names = section(j, "__objc_methname");
    if (names) names->size = j->strings_size;
    buffer chains = write_pointers(j), cmds = {0}, file = {0};
    const part *last = j->parts + j->part_count - 1;
    uint64_t link_va = last->now + last->size, link_at = 0;
    for (int i = 0; i < j->part_count; i++) link_at += j->parts[i].size;
    const char *id = strrchr(j->self->path, '/') + 1;
    qsort(j->sects, (size_t)j->sect_count, sizeof *j->sects, by_place);
    uint32_t n = 0;
    uint64_t at = 0;
    for (int i = 0; i < j->part_count; i++, n++) {
        part *p = j->parts + i;
        uint32_t many = 0;
        for (int k = 0; k < j->sect_count; k++) many += !strcmp(j->sects[k].seg, p->seg);
        put32(j, &cmds, 0x19), put32(j, &cmds, 72 + 80 * many);
        put(j, &cmds, p->seg, 16);
        put64(j, &cmds, p->now), put64(j, &cmds, p->size), put64(j, &cmds, at), put64(j, &cmds, p->size);
        put32(j, &cmds, p->prot), put32(j, &cmds, p->prot), put32(j, &cmds, many), put32(j, &cmds, 0);
        for (int k = 0; k < j->sect_count; k++) {
            sect *s = j->sects + k;
            if (strcmp(s->seg, p->seg)) continue;
            put(j, &cmds, s->name, 16), put(j, &cmds, s->seg, 16);
            uint32_t kind = s->flags & 0xFF;
            put64(j, &cmds, s->now), put64(j, &cmds, s->size);
            put32(j, &cmds, (uint32_t)(at + s->now - p->now)), put32(j, &cmds, s->align);
            put32(j, &cmds, 0), put32(j, &cmds, 0);
            put32(j, &cmds, kind == 1 || kind == 6 || kind == 8 ? s->flags & ~0xFFu : s->flags);
            put32(j, &cmds, 0), put32(j, &cmds, 0), put32(j, &cmds, 0);
        }
        at += p->size;
    }
    uint32_t names_at = (uint32_t)(link_at + chains.n), sign_at = (uint32_t)UP(names_at + UP(j->self->trie_size, 8), 16);
    uint32_t pages = (sign_at + 4095) / 4096, code_size = 88 + (uint32_t)strlen(id) + 1 + 32 * pages, sign_size = (uint32_t)UP(20 + code_size, 16);
    put32(j, &cmds, 0x19), put32(j, &cmds, 72);
    put(j, &cmds, "__LINKEDIT\0\0\0\0\0", 16);
    put64(j, &cmds, link_va), put64(j, &cmds, UP(sign_at + sign_size - link_at, PAGE)), put64(j, &cmds, link_at), put64(j, &cmds, sign_at + sign_size - link_at);
    put32(j, &cmds, 1), put32(j, &cmds, 1), put32(j, &cmds, 0), put32(j, &cmds, 0), n++;
    put(j, &cmds, (uint32_t[]){0x80000034, 16, (uint32_t)link_at, (uint32_t)chains.n}, 16), n++;
    put(j, &cmds, (uint32_t[]){0x80000033, 16, names_at, j->self->trie_size}, 16), n++;
    put(j, &cmds, (uint32_t[]){2, 24, names_at, 0, names_at, 0}, 24), n++;
    put32(j, &cmds, 0xB), put32(j, &cmds, 80), put(j, &cmds, NULL, 72), n++;
    uint32_t q = 0;
    for (uint32_t c = 0; c < j->self->n; c++) {
        const uint8_t *k = j->self->cmds + q;
        uint32_t what = u32(k);
        q += u32(k + 4);
        if (what == 0x19 || what == 2 || what == 0xB || what == 0x80000033 || what == 0x80000022 || what == 0x26 || what == 0x29 || what == 0x1E || what == 0x1D) continue;
        put(j, &cmds, k, u32(k + 4)), n++;
    }
    put(j, &cmds, (uint32_t[]){0x1D, 16, sign_at, sign_size}, 16), n++;
    uint64_t first = ~0ull;
    for (int i = 0; i < j->sect_count; i++)
        if (!strcmp(j->sects[i].seg, "__TEXT") && j->sects[i].now < first) first = j->sects[i].now;
    if (32 + cmds.n > first) fail(j, "no room for the head");
    uint8_t head[32];
    at_va(j, j->self->va, head, 32);
    w32(head + 16, n), w32(head + 20, (uint32_t)cmds.n), w32(head + 24, u32(head + 24) & 0x3FFEFFFF);
    memcpy(text->data, head, 32), memcpy(text->data + 32, cmds.p, cmds.n);
    for (int i = 0; i < j->part_count; i++) put(j, &file, j->parts[i].data, j->parts[i].size);
    put(j, &file, chains.p, chains.n);
    move_names(j, text->now);
    put(j, &file, j->self->names, j->self->trie_size);
    put(j, &file, NULL, sign_at - file.n);
    uint8_t *code = room(j, sign_size), *d = code + 20;
    be(code, 0xFADE0CC0), be(code + 4, 20 + code_size), be(code + 8, 1), be(code + 12, 0), be(code + 16, 20);
    be(d, 0xFADE0C02), be(d + 4, code_size), be(d + 8, 0x20400), be(d + 12, 2);
    be(d + 16, 88 + (uint32_t)strlen(id) + 1), be(d + 20, 88), be(d + 24, 0), be(d + 28, pages), be(d + 32, sign_at);
    d[36] = 32, d[37] = 2, d[38] = 0, d[39] = 12;
    be(d + 68, 0), be(d + 76, (uint32_t)text->size), strcpy((char *)d + 88, id);
    for (uint32_t i = 0; i < pages; i++) {
        size_t from = 4096ull * i, some = sign_at - from < 4096 ? sign_at - from : 4096;
        sha256(file.p + from, some, d + 88 + strlen(id) + 1 + 32 * i);
    }
    uint8_t full[32];
    sha256(d, code_size, full);
    memcpy(hash, full, 20);
    put(j, &file, code, sign_size);
    FILE *f = fopen(out, "wb");
    bool ok = f && fwrite(file.p, 1, file.n, f) == file.n;
    if (f) ok &= !fclose(f);
    if (!ok) fail(j, "%.150s can't be written", out);
    snprintf(j->why, 200, "%zu bytes, %d names, %d own pointers, %d texts, %d selector loads, %d methods in %d lists, %d protocols, %d for unwinding",
        file.n, j->did.binds, j->did.rebases, j->did.texts, j->did.selectors, j->did.methods, j->did.lists, j->did.protocols, j->did.unwind);
    free(chains.p), free(cmds.p), free(file.p), free(code);
}

static void all(job *j, const char *path, const char *out, uint8_t hash[20], size_t texts) {
    uint8_t head[0x140];
    at_file(j, 0, head, sizeof head);
    if (memcmp(head, "dyld_v1  arm64e", 16)) fail(j, "not a library cache for arm64e");
    j->map_count = u32(head + 0x13C), j->image_count = u32(head + 28);
    if (!j->map_count || j->map_count > 8 || j->image_count > 5000) fail(j, "an unknown form of library cache");
    for (uint32_t i = 0; i < j->map_count; i++) {
        uint8_t m[56];
        at_file(j, u32(head + 0x138) + 56 * i, m, 56);
        j->maps[i] = (mapping){u64(m), u64(m + 8), u64(m + 16), u64(m + 24), u64(m + 32), u32(m + 52)};
    }
    j->image_list = room(j, 32 * j->image_count);
    at_file(j, u32(head + 24), j->image_list, 32 * j->image_count);
    j->paths.trie_size = (uint32_t)u64(head + 272);
    j->paths.names = room(j, j->paths.trie_size);
    at_va(j, u64(head + 264), j->paths.names, j->paths.trie_size);
    if (!(j->self = load(j, path))) fail(j, "it isn't in this cache");
    take_head(j);
    lay_out(j);
    if (texts) {
        uint64_t less = j->parts[0].size - UP(j->strings_now + texts, PAGE);
        j->parts[0].size -= less;
        for (int i = 1; i < j->part_count; i++) j->parts[i].now -= less;
        for (int i = 0; i < j->sect_count; i++)
            if (strcmp(j->sects[i].seg, "__TEXT")) j->sects[i].now -= less;
    }
    take_imports(j);
    take_pointers(j);
    take_objc(j);
    take_code(j);
    take_unwind(j);
    if (texts) write_file(j, out, hash);
}

static bool once(job *j, const char *path, const char *out, uint8_t hash[20], size_t texts) {
    bool ok = !setjmp(j->out);
    if (ok) all(j, path, out, hash, texts);
    for (int i = 0; i < j->part_count; i++) free(j->parts[i].data);
    for (int i = 0; i < j->loaded; i++) free(j->images[i].cmds), free(j->images[i].names);
    for (int i = 0; j->imports && i < j->import_count; i++) free((char *)j->imports[i].name);
    free(j->imports), free(j->fixups), free(j->moved), free(j->image_list), free(j->paths.names);
    return ok;
}

bool lift(cache_reader read, void *ctx, const char *path, const char *out, uint8_t hash[20], char why[200]) {
    job *j = calloc(1, sizeof *j);
    if (!j) return false;
    *j = (job){.read = read, .ctx = ctx, .why = why};
    bool ok = once(j, path, out, hash, 0);
    size_t texts = j->strings_size + 1;
    if (ok) {
        memset(j, 0, sizeof *j);
        *j = (job){.read = read, .ctx = ctx, .why = why};
        ok = once(j, path, out, hash, texts);
    }
    free(j);
    return ok;
}
