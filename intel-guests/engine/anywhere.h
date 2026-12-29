// SPDX-License-Identifier: Apache-2.0
//
// One translation for a program wherever it lies, a part of the engine's translate.c (kept.patch includes it there, before fetch_walk).
//
// macOS draws a program's address anew for each process, so a page of code was shared only by those that had it at the same address, and else copied: a million blocks a
// second in a build. But all of a program moves together. So such a page gets a home, the address that its first process had it at, and its blocks are translated for that.
// Each address space notes how far the program lies from home, and code that needs one of the program's addresses adds it: a load and two additions, where three moves were.
//
// Programs of one process move apart from each other, the dynamic linker from the program that it loads. So there are KINDS of such pages; a page is of one kind in all
// address spaces, and an address space has one distance for each kind. A page that doesn't fit is copied as before.
//
// The distances lie in the first places of the address space's lookup table, whose address translated code has at hand, under a key that no lookup ever has. They are
// written before the first block that uses them can be found, and stay while one can run.
//
// UVM_VMM_ENGINE_ANYWHERE=0 does without.
static int tr_kind = -1; // of the page that is being translated, and how far it lies from home
static u64 tr_moved;

static u64 *hash_table(int view);
static void hash_lock(int view), hash_unlock(int view), tags_clear(int view);
static HostBlock *block_at(u32 word);
static u32 hash_entries(int view);

typedef struct {
    u64 home;
    u32 kind; // + 1
} PageHome;
static PageHome *page_home; // by frame
static struct {
    u64 low, high; // pages of each kind that were seen
} kind_seen[MAX_VIEWS][ANY_KINDS];
static u64 anywhere_given, anywhere_distances, anywhere_not, anywhere_again;

static u64 *any_places(int view, u32 kind) { return hash_table(view) + 2 * ANY_PARTS * kind; }

static bool any_distance(int view, u32 kind, u64 *moved) {
    const u64 at = any_places(view, kind)[1];
    *moved = at - ANY_ORIGIN;
    return at != 0;
}

// Where a block lies in an address space.
static u64 rip_here(const HostBlock *hb, int view) {
    const int kind = KEY_KIND(hb->view);
    u64 moved = 0;
    if (kind >= 0)
        any_distance(view, (u32)kind, &moved);
    return hb->rip + moved;
}

static void any_table_new(u64 *t) {
    for (u32 i = 0; i < ANY_PLACES; i++)
        t[i * 2] = ANY_KEY;
}

static void anywhere_init(void) {
    const char *how = getenv("UVM_VMM_ENGINE_ANYWHERE");
    free(page_home);
    page_home = NULL;
    memset(kind_seen, 0, sizeof kind_seen);
    tr_kind = -1;
    tr_moved = 0;
    if (!cfg.priv)
        return;
    for (int view = 0; view < MAX_VIEWS; view++)
        any_table_new((u64 *)(cfg.priv + OFF_HASH + (u64)view * HASH_BYTES));
    if (!how || strcmp(how, "0"))
        page_home = calloc(cfg.ram_size >> 12, sizeof *page_home);
}

static void any_forget(int view) {
    u64 *t = hash_table(view);
    for (u32 i = 0; i < ANY_PLACES; i++)
        t[i * 2 + 1] = 0;
    memset(kind_seen[view], 0, sizeof kind_seen[view]);
}

static void any_put(int view, u32 kind, u64 moved) {
    u64 *t = any_places(view, kind);
    hash_lock(view);
    for (u32 part = 0; part < ANY_PARTS; part++)
        __atomic_store_n(&t[part * 2 + 1], moved + ANY_ORIGIN + ((u64)part << 24), __ATOMIC_RELEASE);
    hash_unlock(view);
    kind_seen[view][kind].low = ~0ULL;
    kind_seen[view][kind].high = 0;
    anywhere_distances++;
}

// A new program can have the page tables, and so the table here, of one that has ended. Its distances go if no block that uses them can be found any more, and
// nobody else runs in the address space.
static bool any_free(int view) {
    u32 inside = 0;
    for (u64 i = 0; i < ctx_ptr->vcpu_count || !i; i++)
        inside += __atomic_load_n(&((EngineCtx *)(cfg.priv + OFF_CTX + i * CTX_SLOT))->view, __ATOMIC_ACQUIRE) == (u64)view;
    if (inside > 1)
        return false;
    hash_lock(view);
    const u64 *t = hash_table(view);
    bool in_use = false;
    for (u32 i = ANY_PLACES, entries = hash_entries(view); i < entries && !in_use; i++) {
        if (t[i * 2] <= ANY_KEY)
            continue;
        for (u32 kind = 0; kind < ANY_KINDS && !in_use; kind++) {
            u64 moved;
            if (!any_distance(view, kind, &moved) || t[i * 2] - moved - ANY_ORIGIN >= (u64)ANY_PARTS << 24)
                continue;
            const HostBlock *hb = block_at((u32)(cc_host(t[i * 2 + 1]) - cc_base));
            in_use = hb && KEY_KIND(hb->view) == (int)kind;
        }
    }
    if (!in_use) {
        any_forget(view);
        tags_clear(view);
        anywhere_again++;
    }
    hash_unlock(view);
    return !in_use;
}

// Of the programs that this address space has, the one that a new page most likely belongs to: the nearest.
static u64 any_guess(int view, u64 page) {
    u64 best = ~0ULL, moved = 0;
    for (u32 kind = 0; kind < ANY_KINDS; kind++) {
        u64 at;
        if (!any_distance(view, kind, &at) || !kind_seen[view][kind].high)
            continue;
        const u64 low = kind_seen[view][kind].low, high = kind_seen[view][kind].high, away = page < low ? low - page : page > high ? page - high : 0;
        if (away < best)
            best = away, moved = at;
    }
    return moved;
}

static void any_first(int view, u64 frame, u64 page) {
    if (page_home && !page_home[frame >> 12].kind)
        page_home[frame >> 12].home = page - any_guess(view, page);
}

// The key for a page that another process had elsewhere, or 0. Sets how far it has moved.
static u32 any_key(int view, u64 frame, u64 page) {
    PageHome *h = page_home ? &page_home[frame >> 12] : NULL;
    if (!h || !h->home)
        return 0;
    const u64 moved = page - h->home;
    u64 at;
    if (h->home - ANY_ORIGIN >= (u64)ANY_PARTS << 24 || !(moved + ANY_ORIGIN)) {
        anywhere_not++;
        return 0;
    }
    if (!h->kind) {
        u32 kind = 0;
        while (kind < ANY_KINDS && !(any_distance(view, kind, &at) && at == moved))
            kind++;
        if (kind == ANY_KINDS)
            for (kind = 0; kind < ANY_KINDS && any_distance(view, kind, &at);)
                kind++;
        if (kind == ANY_KINDS) {
            anywhere_not++;
            h->home = page - any_guess(view, page);
            return 0;
        }
        h->kind = kind + 1;
    }
    const u32 kind = h->kind - 1;
    if (any_distance(view, kind, &at) && at != moved && !any_free(view)) {
        anywhere_not++;
        return 0;
    }
    if (!any_distance(view, kind, &at) || at != moved)
        any_put(view, kind, moved);
    if (page < kind_seen[view][kind].low)
        kind_seen[view][kind].low = page;
    if (page > kind_seen[view][kind].high)
        kind_seen[view][kind].high = page;
    tr_kind = (int)kind;
    tr_moved = moved;
    anywhere_given++;
    return KEY_PAGE | (ANY_WAY + kind) << PAGE_WAY_SHIFT | (u32)(frame >> 12);
}

// An address of the program in a word that the monitor reads: it adds the distance of the kind named in the highest bits.
static u64 any_mark(u64 v) { return tr_kind >= 0 ? v | (u64)(tr_kind + 1) << 60 : v; }
static u64 any_plain(u64 v) { return v >> 60 && v >> 60 <= ANY_KINDS ? v << 4 >> 4 : v; }

// Three words: an address of a program that has moved.
static bool any_fits(u64 v) { return v - ANY_ORIGIN < (u64)ANY_PARTS << 24; }
static void any_words(u32 *at, int kind, u64 v) {
    const u32 rd = at[0] & 31, off = (u32)(v - ANY_ORIGIN), place = ((u32)kind * ANY_PARTS + (off >> 24)) * 2 + 1;
    at[0] = 0xF9400000u | place << 10 | R_HASH << 5 | rd;
    at[1] = 0x91400000u | (off >> 12 & 0xfff) << 10 | rd << 5 | rd;
    at[2] = 0x91000000u | (off & 0xfff) << 10 | rd << 5 | rd;
}
// The same for any other, as in data that is taken for code: 24 bits at a time, the higher ones where an addition reaches them.
static void any_far(int rd, u64 v) {
    const i64 far = (i64)(v - ANY_ORIGIN);
    const u64 off = (u64)(far < 0 ? -far : far);
    const u32 op = far < 0 ? 0xD1000000u : 0x91000000u, regs = (u32)rd << 5 | (u32)rd;
    E(0xF9400000u | ((u32)tr_kind * ANY_PARTS * 2 + 1) << 10 | R_HASH << 5 | (u32)rd);
    for (int half = 0; half < 2; half++) {
        const u32 bits = off >> (24 * half) & 0xffffff;
        E(op | 1u << 22 | bits >> 12 << 10 | regs);
        E(op | (bits & 0xfff) << 10 | regs);
        E(0x93C00000u | (u32)rd << 16 | (half ? 40u : 24u) << 10 | regs);
    }
}
bool tr_moves(void) { return tr_kind >= 0; }
