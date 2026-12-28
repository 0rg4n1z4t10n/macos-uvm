#include "join.h"
#include <stdarg.h>
#include <stdbool.h>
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

enum { PAGE = 0x4000, SEGMENTS = 32, SECTIONS = 96, NEEDS = 512, NAMES_ONCE = 12 };
enum { HEAD, TEXT, EXEC, CONST, INFO, DATA, LINK, REGIONS };
static const char *const region_names[] = {"__TEXT", "__PRELINK_TEXT", "__TEXT_EXEC", "__DATA_CONST", "__PRELINK_INFO", "__DATA", "__LINKEDIT"};
static const uint8_t region_prot[] = {1, 1, 5, 1, 3, 3, 1};

typedef struct { char name[17]; uint64_t addr, used, file, filled, at, room; int region; uint32_t prot; } segment;
typedef struct { const char *name; uint64_t at; } symbol;
typedef struct { symbol *s; size_t n; } symbols;
typedef struct {
    const join_part *in;
    const uint8_t *m;
    segment seg[SEGMENTS];
    struct { int seg; uint64_t addr; } sect[SECTIONS];
    int segs, sects, *needs, need_count;
    uint32_t sym, syms, str, strs, fix, fix_size, split, split_size;
    uint64_t base, at;
    symbols out, own;
    bool sorted;
} part;
typedef struct { const char *id; symbols s; } set;
typedef struct { uint64_t at, to; const char *bind; uint16_t mix; uint8_t key; bool sign, by_place, missing; } fixup;
typedef struct { uint64_t at; int64_t above; int of; bool done; } table;
typedef struct { uint64_t at, to; } target;

typedef struct {
    part *p;
    set *sets;
    fixup *f;
    table *t;
    symbol *names, *classes;
    target *targets;
    uint8_t *image;
    size_t count, set_count, fixes, fix_room, tables, name_count, class_count, target_room, target_count;
    uint64_t base, start[REGIONS], size[REGIONS], end, names_at;
    char *note;
    size_t room;
    bool bad;
    unsigned moved, bound, patched, unresolved, stood_in;
} work;

static uint32_t r32(const void *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint64_t r64(const void *p) { uint64_t v; memcpy(&v, p, 8); return v; }
static void w32(void *p, uint32_t v) { memcpy(p, &v, 4); }
static void w64(void *p, uint64_t v) { memcpy(p, &v, 8); }
static uint64_t up(uint64_t v, uint64_t to) { return (v + to - 1) & ~(to - 1); }

static bool stop(work *w, const char *form, ...) {
    if (!w->bad) {
        va_list a;
        va_start(a, form);
        vsnprintf(w->note, w->room, form, a);
        va_end(a);
    }
    w->bad = true;
    return false;
}

static int by_name(const void *a, const void *b) { return strcmp(((const symbol *)a)->name, ((const symbol *)b)->name); }
static int by_at(const void *a, const void *b) {
    uint64_t x = ((const symbol *)a)->at, y = ((const symbol *)b)->at;
    return x < y ? -1 : x > y ? 1 : ((const char *)a < (const char *)b ? -1 : 1);
}
static int by_fix(const void *a, const void *b) { return ((const fixup *)a)->at < ((const fixup *)b)->at ? -1 : ((const fixup *)a)->at > ((const fixup *)b)->at; }
static int by_table(const void *a, const void *b) { return ((const table *)a)->at < ((const table *)b)->at ? -1 : ((const table *)a)->at > ((const table *)b)->at; }

static const symbol *look(const symbols *s, const char *name) {
    symbol key = {name, 0};
    return s->n ? bsearch(&key, s->s, s->n, sizeof key, by_name) : NULL;
}

static fixup *fix_at(work *w, uint64_t at) {
    fixup key = {.at = at};
    return bsearch(&key, w->f, w->fixes, sizeof key, by_fix);
}

/* ---- reading ---- */

static bool read_part(work *w, part *p) {
    const uint8_t *m = p->m = p->in->exe;
    size_t n = p->in->exe_size;
    if (n < 32 || r32(m) != 0xfeedfacf || r32(m + 4) != 0x0100000c || (r32(m + 8) & 0xff) != 2) return stop(w, "%s isn't built for arm64e", p->in->id);
    size_t at = 32;
    for (uint32_t i = r32(m + 16); i--;) {
        if (at + 8 > n || r32(m + at + 4) < 8 || at + r32(m + at + 4) > n) return stop(w, "%s has a broken header", p->in->id);
        const uint8_t *c = m + at;
        at += r32(c + 4);
        if (r32(c) == 2) p->sym = r32(c + 8), p->syms = r32(c + 12), p->str = r32(c + 16), p->strs = r32(c + 20);
        if (r32(c) == 0x80000034) p->fix = r32(c + 8), p->fix_size = r32(c + 12);
        if (r32(c) == 0x1e) p->split = r32(c + 8), p->split_size = r32(c + 12);
        if (r32(c) != 0x19) continue;
        if (p->segs == SEGMENTS) return stop(w, "%s has too many segments", p->in->id);
        segment *s = &p->seg[p->segs];
        memcpy(s->name, c + 8, 16);
        s->addr = r64(c + 24), s->used = r64(c + 32), s->file = r64(c + 40), s->filled = r64(c + 48), s->prot = r32(c + 60);
        uint32_t sections = r32(c + 64);
        for (uint32_t k = 0; k < sections; k++) {
            if (++p->sects == SECTIONS) return stop(w, "%s has too many sections", p->in->id);
            const uint8_t *e = c + 72 + 80 * k;
            p->sect[p->sects].seg = p->segs, p->sect[p->sects].addr = r64(e + 32);
            s->used = r64(e + 32) + r64(e + 40) - s->addr;
            if (r32(e + 52) > 14) return stop(w, "%s wants a larger alignment", p->in->id);
        }
        if (s->filled > s->used) s->filled = s->used;
        if (s->file + s->filled > n) return stop(w, "%s is cut short", p->in->id);
        if (!strcmp(s->name, "__TEXT")) p->base = s->addr;
        bool fixed = !strcmp(s->name, "__DATA_CONST") || !strcmp(s->name, "__PPLDATA_CONST") || !strcmp(s->name, "__LASTDATA_CONST");
        s->region = !strcmp(s->name, "__LINKEDIT") || !strcmp(s->name, "__LINKINFO") ? LINK : s->prot & 4 ? EXEC : fixed ? CONST : s->prot & 2 ? DATA : TEXT;
        if (!strcmp(s->name, "__CTF")) s->used = s->filled = 0;
        p->segs++;
    }
    if (!p->segs || strcmp(p->seg[0].name, "__TEXT") || !p->split_size || m[p->split] != 0x7f) return stop(w, "%s can't be taken apart", p->in->id);
    return true;
}

static bool lay_out(work *w) {
    size_t commands = 32 + 24 + 24 + 288 + 16 + 72 * REGIONS + 80 * 2;
    for (size_t i = 0; i < w->count; i++) if (w->p[i].m) commands += up(32 + strlen(w->p[i].in->id) + 1, 8);
    w->size[HEAD] = up(commands, PAGE);
    for (int pass = 0; pass < 2; pass++) {
        for (size_t i = 0; i < w->count; i++) {
            for (int k = 0; w->p[i].m && k < w->p[i].segs; k++) {
                segment *s = &w->p[i].seg[k];
                bool symbols = !strcmp(s->name, "__LINKEDIT");
                if (symbols != pass) continue;
                if (symbols && i) s->used = s->filled = 0;
                uint64_t whole = s->region == LINK ? 0x1000 : PAGE;
                s->at = w->size[s->region], s->room = up(s->used, whole);
                w->size[s->region] += s->room;
            }
        }
        w->size[LINK] = up(w->size[LINK], PAGE);
    }
    for (int r = 0; r < REGIONS; r++) w->start[r] = w->end, w->end += w->size[r] = up(w->size[r], PAGE);
    if (w->end >= 1 << 30) return stop(w, "the collection would be larger than 1 GB");
    for (size_t i = 0; i < w->count; i++) {
        for (int k = 0; w->p[i].m && k < w->p[i].segs; k++) w->p[i].seg[k].at += w->start[w->p[i].seg[k].region];
        if (w->p[i].m) w->p[i].at = w->p[i].seg[0].at;
    }
    return true;
}

static int segment_of(const part *p, uint64_t addr) {
    for (int k = 0; k < p->segs; k++) if (addr >= p->seg[k].addr && addr < p->seg[k].addr + (p->seg[k].room ? p->seg[k].room : 1)) return k;
    return -1;
}

/* ---- references between a part's segments, from its own list ---- */

static target *slot(work *w, uint64_t at) {
    size_t i = (at >> 2) * 0x9e3779b97f4a7c15ull >> 40 & (w->target_room - 1);
    while (w->targets[i].at && w->targets[i].at != at) i = (i + 1) & (w->target_room - 1);
    return &w->targets[i];
}

static bool remember(work *w, uint64_t at, uint64_t to) {
    if (w->target_count * 2 >= w->target_room) {
        target *old = w->targets;
        size_t n = w->target_room;
        w->target_room = n ? n * 2 : 1 << 18, w->targets = calloc(w->target_room, sizeof(target));
        if (!w->targets) return stop(w, "no memory");
        for (size_t i = 0; i < n; i++) if (old[i].at) *slot(w, old[i].at) = old[i];
        free(old);
    }
    target *t = slot(w, at);
    w->target_count += !t->at;
    t->at = at, t->to = to;
    return true;
}

static uint64_t number(const uint8_t **p, const uint8_t *end) {
    uint64_t v = 0;
    for (int s = 0; *p < end; s += 7) {
        uint8_t b = *(*p)++;
        if (s < 64) v |= (uint64_t)(b & 0x7f) << s;
        if (!(b & 0x80)) break;
    }
    return v;
}

static bool refer(work *w, const part *p, uint64_t kind, uint64_t from, uint64_t to, int64_t change) {
    uint8_t *at = w->image + from;
    uint32_t v = r32(at);
    int64_t way = (int64_t)(to - from), pages = (int64_t)(to >> 12) - (int64_t)(from >> 12);
    switch (kind) {
    case 2: case 13:
        return remember(w, from, to);
    case 3:
        way = (int32_t)v + change;
        if (way != (int32_t)way) break;
        w32(at, (uint32_t)way);
        return true;
    case 4:
        w64(at, r64(at) + (uint64_t)change);
        return true;
    case 5:
        if ((v & 0x9f000000) == 0x90000000) w32(at, (v & 0x9f00001f) | ((uint32_t)pages & 3) << 29 | ((uint32_t)(pages >> 2) & 0x7ffff) << 5);
        return true;
    case 6: {
        uint32_t low = to & 0xfff, scale = 0;
        if ((v & 0x3b000000) == 0x39000000) scale = v >> 30 ? v >> 30 : (v & 0x04800000) == 0x04800000 ? 4 : 0;
        else if ((v & 0xffc00000) != 0x91000000) {
            if (v == 0xd503201f) return true;
            break;
        }
        if (low & ((1u << scale) - 1)) break;
        w32(at, (v & 0xffc003ff) | low >> scale << 10);
        return true;
    }
    case 7:
        if (!change) return true;
        if (way < -(1 << 27) || way >= 1 << 27) break;
        w32(at, (v & 0xfc000000) | ((uint32_t)(way >> 2) & 0x03ffffff));
        return true;
    case 12:
        if (change) w32(at, (uint32_t)(to - p->at));
        return true;
    }
    return stop(w, "%s: a reference of kind %d at %#llx can't be moved", p->in->id, (int)kind, (unsigned long long)(from - p->at));
}

static bool move(work *w, part *p) {
    for (int k = 0; k < p->segs; k++) memcpy(w->image + p->seg[k].at, p->m + p->seg[k].file, p->seg[k].filled);
    const uint8_t *at = p->m + p->split + 1, *end = p->m + p->split + p->split_size;
    p->sect[0].seg = 0, p->sect[0].addr = p->seg[0].addr;
    for (uint64_t pairs = number(&at, end); pairs--;) {
        uint64_t a = number(&at, end), b = number(&at, end), places = number(&at, end), to = 0;
        if (a > (uint64_t)p->sects || b > (uint64_t)p->sects) return stop(w, "%s: its list of references is broken", p->in->id);
        const segment *sa = &p->seg[p->sect[a].seg], *sb = &p->seg[p->sect[b].seg];
        uint64_t from_start = sa->at + p->sect[a].addr - sa->addr, to_start = sb->at + p->sect[b].addr - sb->addr;
        int64_t change = (int64_t)((sb->at - sb->addr) - (sa->at - sa->addr));
        while (places--) {
            to += number(&at, end);
            for (uint64_t kinds = number(&at, end); kinds--;) {
                uint64_t kind = number(&at, end), n = number(&at, end), from = 0;
                while (n--) {
                    from += number(&at, end);
                    if (from_start + from + 8 > w->end || at > end) return stop(w, "%s: its list of references is broken", p->in->id);
                    if (!refer(w, p, kind, from_start + from, to_start + to, change)) return false;
                    w->moved++;
                }
            }
        }
    }
    return true;
}

/* ---- names ---- */

static bool read_names(work *w, part *p) {
    const char *names = (const char *)p->m + p->str;
    if (p->sym + 16ull * p->syms > p->in->exe_size || (uint64_t)p->str + p->strs > p->in->exe_size) return stop(w, "%s: its names are cut short", p->in->id);
    p->out.s = calloc(p->syms + 1, sizeof(symbol)), p->own.s = calloc(p->syms + 1, sizeof(symbol));
    if (!p->out.s || !p->own.s) return stop(w, "no memory");
    for (uint32_t i = 0; i < p->syms; i++) {
        const uint8_t *e = p->m + p->sym + 16 * i;
        if (e[4] & 0xe0 || (e[4] & 0x0e) != 0x0e || !e[5] || e[5] > p->sects || r32(e) >= p->strs) continue;
        const segment *s = &p->seg[p->sect[e[5]].seg];
        symbols *l = e[4] & 1 ? &p->out : &p->own;
        l->s[l->n++] = (symbol){names + r32(e), r64(e + 8) - s->addr + s->at};
    }
    return true;
}

/* The text between OPEN and CLOSE, and AT moves behind it. */
static char *between(const char **at, const char *end, const char *open, const char *close) {
    size_t n = strlen(open);
    const char *a = memmem(*at, (size_t)(end - *at), open, n), *b = a ? memmem(a + n, (size_t)(end - a) - n, close, strlen(close)) : NULL;
    if (!b) return NULL;
    *at = b + strlen(close);
    return strndup(a + n, (size_t)(b - a) - n);
}

static bool read_sets(work *w, const char *at, size_t n) {
    const char *end = at + n;
    const symbols *k = &w->p[0].out;
    char *word, *name = NULL, *alias = NULL, *prefix = NULL;
    set *s = NULL;
    size_t room = 0;
    while ((at = memchr(at, '<', (size_t)(end - at)))) {
        if (!strncmp(at, "<key>", 5) && (word = between(&at, end, "<key>", "</key>"))) {
            char **to = !strcmp(word, "SymbolName") ? &name : !strcmp(word, "AliasTarget") ? &alias : !strcmp(word, "SymbolPrefix") ? &prefix : NULL;
            bool id = !strcmp(word, "CFBundleIdentifier");
            free(word);
            if (to) *to = between(&at, end, "<string>", "</string>");
            if (!id) continue;
            w->sets = realloc(w->sets, (w->set_count + 1) * sizeof(set));
            if (!w->sets) return stop(w, "no memory");
            s = &w->sets[w->set_count++], *s = (set){between(&at, end, "<string>", "</string>"), {NULL, 0}}, room = 0;
            continue;
        }
        if (!strncmp(at, "</dict>", 7) && s && (name || prefix)) {
            size_t more = prefix ? k->n : 1;
            if (s->s.n + more > room) s->s.s = realloc(s->s.s, (room = (s->s.n + more) * 2) * sizeof(symbol));
            if (!s->s.s) return stop(w, "no memory");
            const symbol *found = name ? look(k, alias ? alias : name) : NULL;
            if (found) s->s.s[s->s.n++] = (symbol){alias ? strdup(name) : found->name, found->at};
            for (size_t i = 0; prefix && i < k->n; i++) if (!strncmp(k->s[i].name, prefix, strlen(prefix))) s->s.s[s->s.n++] = k->s[i];
            free(name), free(alias), free(prefix), name = alias = prefix = NULL;
        }
        at++;
    }
    for (size_t i = 0; i < w->set_count; i++) {
        s = &w->sets[i];
        if (s->s.n) qsort(s->s.s, s->s.n, sizeof(symbol), by_name);
        /* Apple's linker knows this function under two names. */
        static const char second[] = "__ZN15OSMetaClassBase25_RESERVEDOSMetaClassBase3Ev";
        const symbol *d = look(&s->s, "__ZN15OSMetaClassBase8DispatchE5IORPC"), *known = look(&s->s, second);
        if (d && known) s->s.s[known - s->s.s].at = d->at;
        if (!d || known) continue;
        uint64_t at = d->at;
        s->s.s = realloc(s->s.s, (s->s.n + 1) * sizeof(symbol));
        if (!s->s.s) return stop(w, "no memory");
        s->s.s[s->s.n++] = (symbol){second, at};
        qsort(s->s.s, s->s.n, sizeof(symbol), by_name);
    }
    return w->set_count || stop(w, "the kernel's list of names can't be read");
}

/* A driver's libraries: >= 0 is a part, < 0 one of the kernel's sets. */
static bool read_needs(work *w, part *p) {
    static const char key[] = "<key>OSBundleLibraries</key>";
    const char *at = p->in->about, *end = at + p->in->about_size;
    const char *a = memmem(at, (size_t)(end - at), key, sizeof key - 1), *b = a ? memmem(a, (size_t)(end - a), "</dict>", 7) : NULL;
    p->needs = calloc(NEEDS, sizeof(int));
    if (!p->needs) return stop(w, "no memory");
    if (!b) return true;
    a += sizeof key - 1;
    for (char *id; (id = between(&a, b, "<key>", "</key>")); free(id)) {
        size_t i = 0;
        while (i < w->set_count && strcmp(w->sets[i].id, id)) i++;
        int found = i < w->set_count ? -1 - (int)i : 0;
        for (i = 1; !found && i < w->count; i++) if (!strcmp(w->p[i].in->id, id)) found = (int)i;
        if (!found && strcmp(id, "com.apple.kernel")) return stop(w, "%s needs %s, which isn't there", p->in->id, id);
        if (p->need_count < NEEDS) p->needs[p->need_count++] = found;
    }
    return true;
}

static const symbol *resolve(work *w, part *p, const char *name) {
    for (int i = 0; i < p->need_count; i++) {
        const symbol *s = look(p->needs[i] < 0 ? &w->sets[-1 - p->needs[i]].s : &w->p[p->needs[i]].out, name);
        if (s) return s;
    }
    return NULL;
}

/* Some drivers name only a part of their libraries and rely on those that the others name. */
static bool widen(work *w, part *p) {
    for (int i = 0; i < p->need_count; i++) {
        const part *n = p->needs[i] > 0 ? &w->p[p->needs[i]] : NULL;
        for (int k = 0; n && k < n->need_count; k++) {
            int known = 0;
            while (known < p->need_count && p->needs[known] != n->needs[k]) known++;
            if (known == p->need_count && p->need_count < NEEDS) p->needs[p->need_count++] = n->needs[k];
        }
    }
    return p->need_count < NEEDS || stop(w, "%s has too many libraries", p->in->id);
}

/* ---- pointers ---- */

/* What a driver of a later release needs and an older one doesn't have, in our own words. An older IOSurface always shows its whole picture. */
static const struct { const char *name; uint32_t code[4]; } OWN[] = {
    {"__ZN9IOSurface24getImageOriginAndExtentsEv", {0x92800009, 0xa900251f, 0xf900091f, 0xd65f03c0}}, /* x8 = {0, 0, no limit, no limit, 0, 0} */
};
static symbol own_code[sizeof OWN / sizeof *OWN];

static const symbol *stand_in(work *w, const part *p, const char *name) {
    for (size_t i = 0; i < sizeof OWN / sizeof *OWN; i++) {
        if (strcmp(name, OWN[i].name)) continue;
        for (int k = 0; k < p->segs; k++) {
            const segment *s = &p->seg[k];
            uint64_t end = s->at + s->room;
            if (s->region != EXEC) continue;
            while (end > s->at && !w->image[end - 1]) end--;
            end = (end + 31) & ~15ull;
            if (end + sizeof OWN[i].code > s->at + s->room) continue;
            memcpy(w->image + end, OWN[i].code, sizeof OWN[i].code);
            own_code[i] = (symbol){OWN[i].name, end};
            return &own_code[i];
        }
    }
    return NULL;
}

static bool read_pointers(work *w, part *p) {
    if (!p->fix_size) return true;
    const uint8_t *h = p->m + p->fix, *starts = h + r32(h + 4), *end = h + p->fix_size;
    uint32_t imports = r32(h + 16), form = r32(h + 20);
    struct { const char *name; const symbol *to; } *b = calloc(imports + 1, sizeof *b);
    if (!b || (imports && form != 1)) return free(b), stop(w, "%s: its list of outside names has an unknown form", p->in->id);
    for (uint32_t i = 0; i < imports; i++) {
        uint32_t e = r32(h + r32(h + 8) + 4 * i);
        b[i].name = (const char *)h + r32(h + 12) + (e >> 9);
        b[i].to = resolve(w, p, b[i].name);
        if (!b[i].to && (e & 0xff) == 0xfd) b[i].to = look(&p->out, b[i].name);
        if (!b[i].to && e & 0x100) b[i].to = look(&w->p[0].out, "_gOSKextUnresolved"), w->unresolved++;
    }
    for (uint32_t k = 0; k < r32(starts) && k < (uint32_t)p->segs; k++) {
        uint32_t o = r32(starts + 4 + 4 * k);
        if (!o) continue;
        const uint8_t *c = starts + o;
        uint32_t page = r32(c + 4) & 0xffff, kind = r32(c + 4) >> 16, pages = r32(c + 20) & 0xffff;
        if (kind != 7 || c + 22 + 2 * pages > end) return free(b), stop(w, "%s: pointers of form %u", p->in->id, kind);
        for (uint32_t i = 0; i < pages; i++) {
            uint16_t first;
            memcpy(&first, c + 22 + 2 * i, 2);
            if (first == 0xffff) continue;
            for (uint64_t at = p->seg[k].at + (uint64_t)i * page + first, next = 1; next; at += next * 4) {
                if (at + 8 > p->seg[k].at + p->seg[k].room) return free(b), stop(w, "%s: its chain of pointers is broken", p->in->id);
                uint64_t v = r64(w->image + at);
                fixup f = {.at = at, .sign = v >> 63};
                next = v >> 51 & 0x7ff;
                if (f.sign) f.mix = (uint16_t)(v >> 32), f.by_place = v >> 48 & 1, f.key = v >> 49 & 3;
                if (v >> 62 & 1) {
                    uint32_t which = v & 0xffff;
                    if (which >= imports) return free(b), stop(w, "%s: its chain of pointers is broken", p->in->id);
                    int64_t plus = f.sign ? 0 : (int64_t)(v >> 32 << 45) >> 45;
                    if (!b[which].to && p->in->loose) b[which].to = stand_in(w, p, b[which].name);
                    if (!b[which].to && p->in->loose) b[which].to = look(&w->p[0].out, f.sign ? "_enodev" : "_gOSKextUnresolved"), w->stood_in++;
                    f.bind = b[which].name, f.missing = !b[which].to, f.to = f.missing ? 0 : b[which].to->at + (uint64_t)plus;
                    w->bound++;
                } else {
                    target *t = slot(w, at);
                    uint64_t old = p->base + (f.sign ? v & 0xffffffff : v & 0x7ffffffffff);
                    if (!f.sign && v >> 43 & 0xff) return free(b), stop(w, "%s: a tagged pointer", p->in->id);
                    int s = t->at ? 0 : segment_of(p, old);
                    if (s < 0) return free(b), stop(w, "%s: a pointer to nowhere, %#llx", p->in->id, (unsigned long long)old);
                    f.to = t->at ? t->to : old - p->seg[s].addr + p->seg[s].at;
                }
                if (w->fixes == w->fix_room && !(w->f = realloc(w->f, (w->fix_room = w->fix_room ? w->fix_room * 2 : 1 << 18) * sizeof(fixup)))) return free(b), stop(w, "no memory");
                w->f[w->fixes++] = f;
            }
        }
    }
    free(b);
    return true;
}

/* ---- tables of C++ functions: a class takes over what its parent has in places that the class only names from outside ---- */

static const symbol *mine(const part *p, const char *name) {
    const symbol *s = look(&p->out, name);
    return s ? s : look(&p->own, name);
}

static const symbol *table_of(const part *p, const char *class, size_t n) {
    char name[1024];
    snprintf(name, sizeof name, "__ZTV%.*s", (int)n, class);
    const symbol *s = mine(p, name);
    if (s) return s;
    snprintf(name, sizeof name, "__ZTVN%.*sE", (int)n, class);
    return mine(p, name);
}

static bool find_tables(work *w) {
    static const char end[] = "10superClassE", meta[] = "10gMetaClassE";
    size_t all = 0;
    for (size_t i = 0; i < w->count; i++) all += w->p[i].out.n + w->p[i].own.n;
    w->names = calloc(all + 1, sizeof(symbol)), w->classes = calloc(all + 1, sizeof(symbol)), w->t = calloc(2 * all + 1, sizeof(table));
    int *of = calloc(all + 1, sizeof(int));
    if (!w->names || !w->classes || !w->t || !of) return stop(w, "no memory");
    for (size_t i = 0; i < w->count; i++) {
        for (int g = 0; g < 2; g++) {
            const symbols *l = g ? &w->p[i].own : &w->p[i].out;
            for (size_t k = 0; k < l->n; k++) {
                w->names[w->name_count++] = l->s[k];
                size_t n = strlen(l->s[k].name);
                if (n > 17 && !strncmp(l->s[k].name, "__ZN", 4) && !strcmp(l->s[k].name + n - 13, meta)) of[w->class_count] = (int)i, w->classes[w->class_count++] = l->s[k];
            }
        }
    }
    const symbol *root = look(&w->p[0].out, "__ZTV11OSMetaClass");
    if (!root) return free(of), stop(w, "the kernel doesn't name its first class");
    w->t[w->tables++] = (table){root->at, -1, 0, true};
    for (size_t i = 0; i < w->count; i++) {
        const part *p = &w->p[i];
        for (int g = 0; g < 2; g++) {
            const symbols *l = g ? &p->own : &p->out;
            for (size_t k = 0; k < l->n; k++) {
                const char *name = l->s[k].name;
                size_t n = strlen(name);
                if (n <= 17 || strncmp(name, "__ZN", 4) || strcmp(name + n - 13, end)) continue;
                const symbol *own = table_of(p, name + 4, n - 17), *above = NULL;
                const fixup *f = fix_at(w, l->s[k].at);
                if (!own) return free(of), stop(w, "%s: no table for %s", p->in->id, name);
                if (!f) {
                    w->t[w->tables++] = (table){own->at, -1, (int)i, true};
                    continue;
                }
                for (size_t c = 0; c < w->class_count && !above; c++) {
                    if (w->classes[c].at == f->to) above = table_of(&w->p[of[c]], w->classes[c].name + 4, strlen(w->classes[c].name) - 17);
                }
                if (!above) return free(of), stop(w, "%s: nothing known of the class above %s", p->in->id, name);
                w->t[w->tables++] = (table){own->at, (int64_t)above->at, (int)i, !i};
                char meta_name[1024];
                snprintf(meta_name, sizeof meta_name, "__ZTVN%.*s9MetaClassE", (int)n - 17, name + 4);
                const symbol *m = mine(p, meta_name);
                if (m) w->t[w->tables++] = (table){m->at, (int64_t)root->at, (int)i, !i};
            }
        }
    }
    free(of);
    qsort(w->t, w->tables, sizeof(table), by_table);
    qsort(w->names, w->name_count, sizeof(symbol), by_at);
    return true;
}

static const char *name_at(work *w, uint64_t at) {
    size_t low = 0, high = w->name_count;
    while (low < high) {
        size_t mid = (low + high) / 2;
        if (w->names[mid].at <= at) low = mid + 1; else high = mid;
    }
    return low && w->names[low - 1].at == at ? w->names[low - 1].name : NULL;
}

static bool patch_table(work *w, table *t, int depth) {
    if (t->done) return true;
    table key = {.at = (uint64_t)t->above};
    table *above = bsearch(&key, w->t, w->tables, sizeof key, by_table);
    if (depth > 64 || (above && !patch_table(w, above, depth + 1))) return stop(w, "%s: a class can't be followed to its start", w->p[t->of].in->id);
    t->done = true;
    for (uint64_t at = 16;; at += 8) {
        fixup *up = fix_at(w, (uint64_t)t->above + at), *f = fix_at(w, t->at + at);
        if (!up) return true;
        if (!f) return stop(w, "%s: %s is shorter than the table above it", w->p[t->of].in->id, name_at(w, t->at));
        if (!f->bind || !strcmp(f->bind, "___cxa_pure_virtual")) continue;
        const char *name = name_at(w, up->to);
        if (!name || (!strcmp(name, f->bind) && !f->missing)) continue;
        f->to = up->to, f->missing = up->missing;
        if (up->sign) f->sign = true, f->mix = up->mix, f->key = up->key, f->by_place = up->by_place;
        w->patched++;
    }
}

/* ---- writing ---- */

static void write_chains(work *w, uint8_t *at, uint32_t *size) {
    uint32_t used = 0x20 + (uint32_t)up(4 + 4 * REGIONS, 8);
    w32(at + 4, 0x20);
    w32(at + 0x20, REGIONS);
    size_t i = 0;
    for (int r = CONST; r <= DATA; r += DATA - CONST) {
        uint32_t pages = (uint32_t)(w->size[r] / PAGE);
        uint8_t *s = at + used;
        w32(at + 0x24 + 4 * r, used - 0x20);
        w32(s, 24 + 2 * pages), w32(s + 4, PAGE | 8 << 16), w64(s + 8, w->start[r]), w32(s + 20, pages);
        memset(s + 22, 0xff, 2 * pages);
        while (i < w->fixes && w->f[i].at < w->start[r]) i++;
        for (; i < w->fixes && w->f[i].at < w->start[r] + w->size[r]; i++) {
            const fixup *f = &w->f[i];
            uint64_t page = (f->at - w->start[r]) / PAGE, next = 0, v;
            if (!i || w->f[i - 1].at < w->start[r] + page * PAGE) s[22 + 2 * page] = (uint8_t)(f->at % PAGE), s[23 + 2 * page] = (uint8_t)(f->at % PAGE >> 8);
            if (i + 1 < w->fixes && f[1].at < w->start[r] + (page + 1) * PAGE) next = (f[1].at - f->at) / 4;
            v = f->to | next << 51;
            if (f->sign) v |= (uint64_t)f->mix << 32 | (uint64_t)f->by_place << 48 | (uint64_t)f->key << 49 | 1ull << 63;
            w64(w->image + f->at, v);
        }
        used += (uint32_t)up(24 + 2 * pages, 8);
    }
    w32(at + 8, used), w32(at + 12, used), w32(at + 20, 1);
    *size = used;
}

static void write_names(work *w, part *p, uint8_t *c) {
    uint8_t *to = w->image + w->names_at;
    memcpy(to, p->m + p->sym, 16ull * p->syms), memcpy(to + 16ull * p->syms, p->m + p->str, p->strs);
    for (uint32_t i = 0; i < p->syms; i++) {
        uint8_t *e = to + 16ull * i;
        if (e[4] & 0xe0 || (e[4] & 0xe) != 0xe || !e[5] || e[5] > p->sects) continue;
        const segment *s = &p->seg[p->sect[e[5]].seg];
        w64(e + 8, w->base + r64(e + 8) - s->addr + s->at);
    }
    w32(c + 8, (uint32_t)w->names_at), w32(c + 12, p->syms), w32(c + 16, (uint32_t)w->names_at + 16 * p->syms), w32(c + 20, p->strs);
    w->names_at += up(16ull * p->syms + p->strs, 8);
}

static void write_header(work *w, part *p) {
    uint8_t *h = w->image + p->at;
    uint32_t n = r32(h + 16), left = 0;
    uint8_t *in = h + 32, *out = in, *end = in + r32(h + 20);
    const segment *l = NULL;
    for (int k = 0; k < p->segs; k++) if (!strcmp(p->seg[k].name, "__LINKEDIT")) l = &p->seg[k];
    bool kernel = p == w->p;
    int k = 0;
    while (n--) {
        uint32_t c = r32(in), size = r32(in + 4);
        uint8_t *next = in + size;
        if (c == 0x19) {
            const segment *s = &p->seg[k++];
            uint32_t sections = r32(in + 64);
            bool symbols = s == l, dropped = !strcmp(s->name, "__CTF");
            uint64_t at = symbols && !kernel ? w->start[LINK] : s->at;
            w64(in + 24, w->base + at), w64(in + 40, at);
            w64(in + 32, symbols && !kernel ? w->size[LINK] : s->room), w64(in + 48, symbols && !kernel ? w->size[LINK] : s->filled);
            for (uint8_t *e = in + 72; sections--; e += 80) {
                w64(e + 32, dropped ? w->base + at : w->base + r64(e + 32) - s->addr + at);
                if (dropped) w64(e + 40, 0), w32(e + 48, 0);
                else if (r32(e + 48)) w32(e + 48, (uint32_t)(r32(e + 48) - s->file + at));
            }
        } else if (c == 2) {
            w32(in + 8, kernel ? (uint32_t)(r32(in + 8) - l->file + l->at) : 0), w32(in + 16, kernel ? (uint32_t)(r32(in + 16) - l->file + l->at) : 0);
            if (!kernel) write_names(w, p, in);
        } else if (c == 0xb && !kernel) {
            memset(in + 8, 0, size - 8);
        } else if (c == 0x26 && kernel) {
            w32(in + 8, (uint32_t)(r32(in + 8) - l->file + l->at));
        }
        if (c != 0x80000034 && c != 0x1e && c != 0x1d && (kernel || (c != 0x26 && c != 0x29))) memmove(out, in, size), out += size, left++;
        in = next;
    }
    memset(out, 0, (size_t)(end - out));
    w32(h + 16, left), w32(h + 20, (uint32_t)(out - h - 32)), w32(h + 24, r32(h + 24) | 0x80000000);
}

typedef struct { char *text; size_t n, room; } words;
static void put(words *t, const char *s, size_t n) {
    if (t->n + n > t->room) t->text = realloc(t->text, t->room = (t->n + n) * 2);
    memcpy(t->text + t->n, s, n), t->n += n;
}
static void say(words *t, const char *form, ...) {
    char s[2048];
    va_list a;
    va_start(a, form);
    int n = vsnprintf(s, sizeof s, form, a);
    va_end(a);
    put(t, s, (size_t)n);
}

/* The numbers have a fixed length, so that the text can be made before the addresses are known. */
static words describe(work *w, const uint8_t id[16]) {
    static const char set64[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    words t = {0};
    char coded[25] = {0};
    for (int i = 0, o = 0; i < 16; i += 3) {
        uint32_t v = (uint32_t)id[i] << 16 | (i < 15 ? (uint32_t)id[i + 1] << 8 | id[i + 2] : 0);
        for (int k = 0; k < 4; k++) coded[o++] = i == 15 && k > 1 ? '=' : set64[v >> (18 - 6 * k) & 63];
    }
    say(&t, "<dict><key>_PrelinkKCID</key><data>%s</data><key>_PrelinkInfoDictionary</key><array>", coded);
    for (size_t i = 0; i < w->count; i++) {
        const part *p = &w->p[i];
        if (!p->in->about) continue;
        const char *a = memmem(p->in->about, p->in->about_size, "<dict>", 6), *z = a;
        for (const char *n = a; n; n = memmem(n + 1, (size_t)(p->in->about + p->in->about_size - n - 1), "</dict>", 7)) z = n;
        if (!a || z == a) {
            stop(w, "%s: its Info.plist can't be read", p->in->id);
            break;
        }
        put(&t, a, (size_t)(z - a));
        say(&t, "<key>_PrelinkBundlePath</key><string>%s</string>", p->in->folder);
        if (p->m) {
            const symbol *k = mine(p, "_kmod_info");
            unsigned long long at = w->base + p->at;
            say(&t, "<key>_PrelinkExecutableRelativePath</key><string>%s</string><key>_PrelinkExecutableLoadAddr</key><integer size=\"64\">0x%016llx</integer>", p->in->program, at);
            say(&t, "<key>_PrelinkExecutableSourceAddr</key><integer size=\"64\">0x%016llx</integer><key>_PrelinkExecutableSize</key><integer size=\"64\">0x%016llx</integer>", at, (unsigned long long)p->seg[0].filled);
            if (k) say(&t, "<key>_PrelinkKmodInfo</key><integer size=\"64\">0x%016llx</integer>", (unsigned long long)(w->base + k->at));
        }
        say(&t, "</dict>");
    }
    say(&t, "</array></dict>");
    put(&t, "", 1);
    return t;
}

static void write_top(work *w, uint32_t chains, uint32_t chains_size, const uint8_t id[16]) {
    uint8_t *h = w->image, *c = h + 32;
    uint32_t n = 4 + REGIONS;
    w32(h, 0xfeedfacf), w32(h + 4, 0x0100000c), w32(h + 8, 2), w32(h + 12, 12);
    w32(c, 0x1b), w32(c + 4, 24), memcpy(c + 8, id, 16), c += 24;
    w32(c, 0x32), w32(c + 4, 24), w32(c + 8, 1), c += 24;
    const part *k = w->p;
    const uint8_t *in = k->m + 32;
    for (uint32_t i = r32(k->m + 16); i--; in += r32(in + 4)) {
        if (r32(in) != 5) continue;
        memcpy(c, in, r32(in + 4));
        uint64_t pc = r64(c + 16 + 32 * 8);
        int s = segment_of(k, pc);
        w64(c + 16 + 32 * 8, s < 0 ? 0 : pc - k->seg[s].addr + k->seg[s].at + w->base);
        c += r32(in + 4);
    }
    w32(c, 0x80000034), w32(c + 4, 16), w32(c + 8, chains), w32(c + 12, chains_size), c += 16;
    for (int r = 0; r < REGIONS; r++) {
        bool one = r == TEXT || r == INFO;
        w32(c, 0x19), w32(c + 4, one ? 152 : 72), strncpy((char *)c + 8, region_names[r], 16);
        w64(c + 24, w->base + w->start[r]), w64(c + 32, w->size[r]), w64(c + 40, w->start[r]), w64(c + 48, w->size[r]);
        w32(c + 56, region_prot[r]), w32(c + 60, region_prot[r]), w32(c + 64, one), c += 72;
        if (!one) continue;
        strcpy((char *)c, r == TEXT ? "__text" : "__info"), strncpy((char *)c + 16, region_names[r], 16);
        w64(c + 32, w->base + w->start[r]), w64(c + 40, w->size[r]), w32(c + 48, (uint32_t)w->start[r]), w32(c + 64, r == TEXT ? 0x80000400 : 0), c += 80;
    }
    for (size_t i = 0; i < w->count; i++) {
        const part *p = &w->p[i];
        if (!p->m) continue;
        uint32_t size = (uint32_t)up(32 + strlen(p->in->id) + 1, 8);
        w32(c, 0x80000035), w32(c + 4, size), w64(c + 8, w->base + p->at), w64(c + 16, p->at), w32(c + 24, 32), strcpy((char *)c + 32, p->in->id), c += size, n++;
    }
    w32(h + 16, n), w32(h + 20, (uint32_t)(c - h - 32));
}

/* The cryptography driver compares its own code with a sum when it starts. The sum has to follow the moved code. */
static void seal(work *w) {
    for (size_t i = 1; i < w->count; i++) {
        const part *p = &w->p[i];
        if (!p->m || strcmp(p->in->id, "com.apple.kec.corecrypto")) continue;
        const uint8_t *sum = NULL, *code = NULL, *c = w->image + p->at + 32;
        size_t n = 0;
        for (uint32_t k = r32(w->image + p->at + 16); k--; c += r32(c + 4)) {
            for (uint32_t s = r32(c) == 0x19 ? r32(c + 64) : 0; s--;) {
                const uint8_t *e = c + 72 + 80 * s;
                if (!strncmp((const char *)e, "__fips_hmacs", 16) && r64(e + 40) == 32) sum = w->image + r64(e + 32) - w->base;
                if (!strncmp((const char *)e, "__text", 16)) code = w->image + r64(e + 32) - w->base, n = r64(e + 40);
            }
        }
        uint8_t *in = sum && code ? malloc(64 + n) : NULL, last[96];
        if (!in) continue;
        memset(in, 0x36, 64), memcpy(in + 64, code, n), memset(last, 0x5c, 64);
        sha256(in, 64 + n, last + 64);
        sha256(last, 96, w->image + (sum - w->image));
        free(in);
    }
}

static int by_place(const void *a, const void *b) {
    const part *x = a, *y = b;
    if (!x->m != !y->m) return x->m ? -1 : 1;
    if (!x->m) return strcmp(x->in->id, y->in->id);
    char s[2][1024];
    snprintf(s[0], 1024, "%s/%s", x->in->folder, x->in->program), snprintf(s[1], 1024, "%s/%s", y->in->folder, y->in->program);
    return strcmp(s[0], s[1]);
}

static bool all_bound(work *w) {
    char list[1536] = "";
    unsigned n = 0;
    for (size_t i = 0; i < w->fixes; i++) {
        if (!w->f[i].missing || n++ >= NAMES_ONCE) continue;
        size_t of = 0;
        for (size_t k = 0; k < w->count; k++) for (int s = 0; w->p[k].m && s < w->p[k].segs; s++) if (w->f[i].at >= w->p[k].seg[s].at && w->f[i].at < w->p[k].seg[s].at + w->p[k].seg[s].room) of = k;
        snprintf(list + strlen(list), sizeof list - strlen(list), " %s for %s", w->f[i].bind, w->p[of].in->id);
    }
    return !n || stop(w, "%u pointers without a target:%s", n, list);
}

uint8_t *join(const join_part *in, int count, const char *sets, size_t sets_size, size_t *size, char *note, size_t room) {
    work *w = calloc(1, sizeof *w);
    uint8_t id[32] = {0};
    words t = {0};
    if (!w || count < 1 || !(w->p = calloc((size_t)count, sizeof(part)))) return free(w), NULL;
    w->count = (size_t)count, w->note = note, w->room = room;
    for (int i = 0; i < count; i++) w->p[i].in = &in[i], w->p[i].m = in[i].exe;
    qsort(w->p + 1, w->count - 1, sizeof(part), by_place);
    bool ok = true;
    for (size_t i = 0; ok && i < w->count; i++) ok = !w->p[i].m || read_part(w, &w->p[i]);
    if (ok) w->base = w->p[0].base, t = describe(w, id), w->size[INFO] = t.n + 128 * w->count /* for the addresses that aren't known yet */, ok = !w->bad;
    free(t.text), t = (words){0};
    uint64_t chains = 0;
    if (ok && (ok = lay_out(w))) {
        chains = w->end;
        w->size[LINK] += up(0x100 + 2 * (w->size[CONST] + w->size[DATA]) / PAGE, PAGE), w->names_at = w->start[LINK] + w->size[LINK];
        for (size_t i = 1; i < w->count; i++) if (w->p[i].m) w->size[LINK] += up(16ull * w->p[i].syms + w->p[i].strs, 8);
        w->size[LINK] = up(w->size[LINK], PAGE), w->end = w->start[LINK] + w->size[LINK];
        w->image = calloc(1, w->end);
        ok = w->image || stop(w, "no memory");
    }
    for (size_t i = 0; ok && i < w->count; i++) ok = !w->p[i].m || (move(w, &w->p[i]) && read_names(w, &w->p[i]));
    if (ok) qsort(w->p[0].out.s, w->p[0].out.n, sizeof(symbol), by_name), ok = read_sets(w, sets, sets_size);
    for (size_t i = 0; ok && i < w->count; i++) if (w->p[i].m) qsort(w->p[i].out.s, w->p[i].out.n, sizeof(symbol), by_name), qsort(w->p[i].own.s, w->p[i].own.n, sizeof(symbol), by_name);
    for (size_t i = 0; ok && i < w->count; i++) ok = !i || read_needs(w, &w->p[i]);
    for (size_t i = 0; ok && i < w->count; i++) ok = !w->p[i].m || (widen(w, &w->p[i]) && read_pointers(w, &w->p[i]));
    if (ok) qsort(w->f, w->fixes, sizeof(fixup), by_fix), ok = find_tables(w);
    for (size_t i = 0; ok && i < w->tables; i++) ok = patch_table(w, &w->t[i], 0);
    if (ok && (ok = all_bound(w))) {
        uint32_t chains_size;
        write_chains(w, w->image + chains, &chains_size);
        for (size_t i = 0; i < w->count; i++) {
            part *p = &w->p[i];
            if (!p->m) continue;
            const symbol *k = i ? mine(p, "_kmod_info") : NULL;
            if (k && r32(w->image + k->at + 8) == 1) w64(w->image + k->at + 0x9c, w->base + p->at), w64(w->image + k->at + 0xa4, p->seg[0].room);
            write_header(w, p);
        }
        seal(w);
        sha256(w->image, w->end, id);
        id[6] = (id[6] & 15) | 0x30, id[8] = (id[8] & 63) | 0x80;
        write_top(w, (uint32_t)chains, chains_size, id);
        t = describe(w, id);
        ok = t.n <= w->size[INFO] || stop(w, "the drivers' descriptions grew");
        if (ok) memcpy(w->image + w->start[INFO], t.text, t.n);
        if (ok) snprintf(note, room, "%zu parts, %llu bytes, %u references moved, %zu pointers, %u of them to other parts, %u taken from the class above, %u optional names not there, %u uses of names that nobody has", w->count,
                 (unsigned long long)w->end, w->moved, w->fixes, w->bound, w->patched, w->unresolved, w->stood_in);
        *size = w->end;
    }
    uint8_t *image = ok ? w->image : (free(w->image), NULL);
    for (size_t i = 0; i < w->count; i++) free(w->p[i].out.s), free(w->p[i].own.s), free(w->p[i].needs);
    for (size_t i = 0; i < w->set_count; i++) free(w->sets[i].s.s);
    free(t.text), free(w->sets), free(w->f), free(w->t), free(w->names), free(w->classes), free(w->targets), free(w->p), free(w);
    return image;
}
