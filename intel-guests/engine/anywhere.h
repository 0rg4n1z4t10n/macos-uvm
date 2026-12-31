// SPDX-License-Identifier: Apache-2.0
//
// One translation for a program wherever it lies, a part of the engine's translate.c (kept.patch includes it there, before fetch_walk).
//
// macOS draws a program's address anew for each process, and with no cache of the system's libraries each library's too. So a page of code was shared only by those that had
// it at the same address, and else copied: a million blocks a second in a build. But all of a program moves together, and so does all of a library. Such an IMAGE gets a
// home in 16 GB that no process uses, its blocks are translated for that, each address space notes how far it has the image from home, and code that needs an address of
// the image adds that: a load and two additions, where three moves were.
//
// What belongs to one image is found by its header, which lies in memory before its code: from a page back to the nearest one that begins like a program and says it's
// long enough. Only the address space's distance decides whether a page's blocks fit, so a wrong guess costs time and nothing else: the page is copied as before.
//
// The distances lie before the entries of the address space's lookup table, whose address translated code has at hand. They are written before the first block that uses
// them can be found, and stay while one can run.
//
// UVM_VMM_ENGINE_ANYWHERE=0 does without.
#define IMAGE_SPAN_MAX (1ULL << 30)
#define VIEW_IMAGES 240u
#define VIEW_HEADS 64u

typedef struct {
    u64 home, span;
    u32 place, places;
    u32 header; // its frame, or ~0 for one of the last start that this one hasn't met yet
    u32 once; // seen at one address only: its pages are at home from the next start on
    u64 sum; // of the header, which tells it from others at the next start
} Image;
static Image images[ANY_PLACES + 1]; // from 1
static u32 image_count, image_places, images_read, images_met;
static u16 place_image[ANY_PLACES];
static u16 *header_image; // by frame

static int tr_image; // that is being translated, 0 for none, and how far it lies from home
static u64 tr_moved;

static struct {
    u16 image[VIEW_IMAGES];
    u32 count, failed;
    struct {
        u64 at, span;
        u32 frame;
    } head[VIEW_HEADS]; // that were found
    u32 heads;
} *view_images;

static u64 *hash_table(int view), *hash_distances(int view);
static void hash_lock(int view), hash_unlock(int view), tags_clear(int view);
static HostBlock *block_at(u32 word);
static u32 hash_entries(int view);
static bool fetch_walk(u64 va, u64 *gpa);
static inline ViewHashes *view_hashes(void);

static u64 anywhere_given, anywhere_distances, anywhere_not, anywhere_again, anywhere_unknown, anywhere_full;

static u64 *page_homes(void) { return (u64 *)(cfg.priv + OFF_PAGE_HOMES); }
static u32 any_place(u64 home) { return (u32)((home - ANY_ORIGIN) >> 24); }
static int image_of(u32 key, u64 home) { return KEY_MOVES(key) && home - ANY_ORIGIN < ANY_SPAN ? place_image[any_place(home)] : 0; }

static bool any_distance(int view, u32 image, u64 *moved) {
    const u32 place = images[image].place;
    const u64 at = __atomic_load_n(&hash_distances(view)[place], __ATOMIC_RELAXED);
    *moved = at - (ANY_ORIGIN + ((u64)place << 24));
    return at != 0;
}

// Where a block lies in an address space.
static u64 rip_here(const HostBlock *hb, int view) {
    const int image = image_of(hb->view, hb->rip);
    u64 moved = 0;
    if (image)
        any_distance(view, (u32)image, &moved);
    return hb->rip + moved;
}

static void anywhere_init(void) {
    const char *how = getenv("UVM_VMM_ENGINE_ANYWHERE");
    free(header_image);
    free(view_images);
    header_image = NULL;
    view_images = NULL;
    image_count = image_places = images_read = images_met = 0;
    memset(place_image, 0, sizeof place_image);
    tr_image = 0;
    tr_moved = 0;
    if (!cfg.priv)
        return;
    if (how && !strcmp(how, "0"))
        return;
    view_images = calloc(MAX_VIEWS, sizeof *view_images);
    header_image = view_images ? calloc(cfg.ram_size >> 12, sizeof *header_image) : NULL;
}

static void any_forget(int view) {
    if (!view_images)
        return;
    u64 *t = hash_distances(view);
    for (u32 i = 0; i < view_images[view].count; i++)
        for (const Image *m = &images[view_images[view].image[i]], *end = m + 1; m < end; m++)
            for (u32 part = 0; part < m->places; part++)
                t[m->place + part] = 0;
    view_images[view].count = view_images[view].failed = view_images[view].heads = 0;
}

static bool any_put(int view, u32 image, u64 moved) {
    const Image *m = &images[image];
    if (view_images[view].count == VIEW_IMAGES)
        return false;
    view_images[view].image[view_images[view].count++] = (u16)image;
    u64 *t = hash_distances(view);
    hash_lock(view);
    for (u32 part = m->place; part < m->place + m->places; part++)
        __atomic_store_n(&t[part], moved + ANY_ORIGIN + ((u64)part << 24), __ATOMIC_RELEASE);
    hash_unlock(view);
    anywhere_distances++;
    return true;
}

// A new program can have the page tables, and so the table here, of one that has ended. The distances of images whose blocks can't be found any more go, if nobody else
// runs in the address space.
static bool any_free(int view, u32 wanted) {
    u32 inside = 0;
    for (u64 i = 0; i < ctx_ptr->vcpu_count || !i; i++)
        inside += __atomic_load_n(&((EngineCtx *)(cfg.priv + OFF_CTX + i * CTX_SLOT))->view, __ATOMIC_ACQUIRE) == (u64)view;
    if (inside > 1 || view_images[view].failed++ % 64)
        return false;
    static bool in_use[ANY_PLACES + 1];
    memset(in_use, 0, image_count + 1);
    hash_lock(view);
    const u64 *t = hash_table(view);
    for (u32 i = 0, entries = hash_entries(view); i < entries; i++) {
        if (t[i * 2] <= 1 || t[i * 2] >> 47)
            continue;
        const HostBlock *hb = block_at((u32)(cc_host(t[i * 2 + 1]) - cc_base));
        if (hb)
            in_use[image_of(hb->view, hb->rip)] = true;
    }
    if (!in_use[wanted]) {
        u32 left = 0;
        for (u32 i = 0; i < view_images[view].count; i++) {
            const u16 image = view_images[view].image[i];
            if (in_use[image]) {
                view_images[view].image[left++] = image;
                continue;
            }
            for (u32 part = 0; part < images[image].places; part++)
                hash_distances(view)[images[image].place + part] = 0;
        }
        view_images[view].count = left;
        view_images[view].failed = 0;
        tags_clear(view);
        anywhere_again++;
    }
    hash_unlock(view);
    return !in_use[wanted];
}

static bool any_read(u64 va, void *to, u32 bytes) {
    for (u32 done = 0, n; done < bytes; done += n) {
        u64 gpa;
        fetch_cache_valid = 0;
        if (!fetch_walk(va + done, &gpa) || gpa >= cfg.ram_size)
            return false;
        n = 4096 - (u32)(gpa & 0xfff);
        if (n > bytes - done)
            n = bytes - done;
        memcpy((u8 *)to + done, ram_at(gpa), n);
    }
    return true;
}

// The bytes from the header at VA to the image's end, or 0 if none begins there.
static u64 image_span(u64 va) {
    u32 head[8], room[1024];
    if (!any_read(va, head, sizeof head) || head[0] != 0xFEEDFACF || head[1] != 0x01000007 || head[4] > 512 || head[5] > sizeof room || !any_read(va + 32, room, head[5]))
        return 0;
    u64 low = 0, high = 0;
    for (u32 at = 0, n = 0; n < head[4] && at + 72 <= head[5] && room[at / 4 + 1] >= 8 && !(room[at / 4 + 1] & 3); at += room[at / 4 + 1], n++) {
        u64 of[4]; // address, size, place in the file and size there
        if (room[at / 4] != 0x19)
            continue;
        memcpy(of, &room[at / 4 + 6], sizeof of);
        if (!of[3] && !high)
            continue; // the hole below a program
        if (!of[2] && !high)
            low = of[0];
        if (of[0] + of[1] > high)
            high = of[0] + of[1];
    }
    return high > low && high - low < IMAGE_SPAN_MAX ? (high - low + 0xfff) & ~0xfffULL : 0;
}

static u64 image_header(u64 page, u64 *span) {
    const u64 least = page > IMAGE_SPAN_MAX ? page - IMAGE_SPAN_MAX : 0;
    for (u64 va = page, gpa; va > least; va -= 4096) {
        u64 table = walk_cr3 & X_ADDR, e = 0;
        int level = 3;
        for (; level > 0; level--) {
            e = table < cfg.ram_size ? *(u64 *)(ram_at(table) + (va >> (12 + 9 * level) & 0x1ff) * 8) : 0;
            if (!(e & X_P) || !(e & X_US) || (level < 3 && e & X_PS))
                break;
            table = e & X_ADDR;
        }
        if (level) { // nothing there
            va &= ~((1ULL << (12 + 9 * level)) - 1);
            if (!va)
                return 0;
            continue;
        }
        for (;; va -= 4096) {
            e = table < cfg.ram_size ? *(u64 *)(ram_at(table) + (va >> 12 & 0x1ff) * 8) : 0;
            gpa = e & X_ADDR;
            if (e & X_P && e & X_US && gpa < cfg.ram_size && *(u32 *)ram_at(gpa) == 0xFEEDFACF && (*span = image_span(va)) > page - va)
                return va;
            if (va <= least)
                return 0;
            if (!(va >> 12 & 0x1ff))
                break;
        }
    }
    return 0;
}

static u64 kept_sum(u64 h, const void *data, size_t n);
static u32 image_new(u32 frame, u64 span, bool once) {
    const u8 *header = ram_at((u64)frame << 12);
    const u32 commands = *(const u32 *)(header + 20);
    const u64 sum = kept_sum(0xcbf29ce484222325ULL, header, commands < 4096 - 32 ? commands + 32 : 4096);
    for (u32 i = 1; i <= images_read; i++)
        if (images[i].header == ~0u && images[i].sum == sum && images[i].span == span) {
            images[i].header = frame;
            header_image[frame] = (u16)i;
            images_met++;
            return i;
        }
    const u32 places = (u32)((span + 0xffffff) >> 24), n = image_count + 1;
    if (image_places + places > ANY_PLACES) {
        anywhere_full++;
        return 0;
    }
    // Small ones don't all begin at the same place of what goes by an address's lower bits.
    const u64 room = (((u64)places << 24) - span) >> 12, off = (n * 0x9E3779B1u >> 8) % (room + 1);
    images[n] = (Image){.home = ANY_ORIGIN + ((u64)image_places << 24) + (off << 12), .span = span, .place = image_places, .places = places, .header = frame, .once = once, .sum = sum};
    for (u32 i = 0; i < places; i++)
        place_image[image_places + i] = (u16)n;
    image_places += places;
    image_count = n;
    header_image[frame] = (u16)n;
    return n;
}

// Which header the page belongs to: its number in the view's list, or -1.
static int any_head(int view, u64 page) {
    u64 gpa, span;
    const u32 heads = view_images[view].heads, known = heads < VIEW_HEADS ? heads : VIEW_HEADS;
    for (u32 i = 0; i < known; i++)
        if (page - view_images[view].head[i].at < view_images[view].head[i].span && fetch_walk(view_images[view].head[i].at, &gpa) && gpa >> 12 == view_images[view].head[i].frame)
            return (int)i;
    const u64 at = image_header(page, &span);
    fetch_cache_valid = 0;
    if (!at || !fetch_walk(at, &gpa))
        return -1;
    const u32 n = view_images[view].heads++ % VIEW_HEADS;
    view_images[view].head[n].at = at;
    view_images[view].head[n].span = span;
    view_images[view].head[n].frame = (u32)(gpa >> 12);
    return (int)n;
}

// Whether a page that nobody has run belongs to a program that others have elsewhere.
static bool any_expected(int view, u64 page) {
    const int n = header_image ? any_head(view, page) : -1;
    fetch_cache_valid = 0;
    fetch_cache_next = 0;
    if (n < 0)
        return false;
    const u32 frame = view_images[view].head[n].frame, image = header_image[frame] ? header_image[frame] : image_new(frame, view_images[view].head[n].span, true);
    return image && !images[image].once;
}

static u64 any_home(int view, u64 page) {
    const int n = any_head(view, page);
    if (n < 0)
        return 0;
    const u32 frame = view_images[view].head[n].frame, image = header_image[frame] ? header_image[frame] : image_new(frame, view_images[view].head[n].span, false);
    images[image].once = false;
    const u64 off = page - view_images[view].head[n].at;
    return image && off < images[image].span ? images[image].home + off : 0;
}

// The key for a page that another process had elsewhere, or 0. Sets how far it has moved.
static u32 any_key(int view, u64 frame, u64 page) {
    if (!header_image)
        return 0;
    u64 *home = page_homes() + (frame >> 12), at;
    if (!*home) {
        const u64 found = any_home(view, page);
        fetch_cache_valid = 0;
        fetch_cache_next = 0;
        __atomic_store_n(home, found ? found | 1 : 2, __ATOMIC_RELEASE);
    }
    if (!(*home & 1)) {
        anywhere_unknown++;
        return 0;
    }
    const u64 moved = page - (*home & ~0xfffULL);
    const u32 image = place_image[any_place(*home)];
    bool known = any_distance(view, image, &at);
    if (known && at != moved) {
        if (!any_free(view, image)) {
            anywhere_not++;
            return 0;
        }
        known = false;
    }
    if (!known && !any_put(view, image, moved)) {
        anywhere_not++;
        return 0;
    }
    tr_image = (int)image;
    tr_moved = moved;
    anywhere_given++;
    return KEY_PAGE | ANY_WAY << PAGE_WAY_SHIFT | (u32)(frame >> 12);
}

// The images of the last start, for kept.h. Not once they have used up most of the places: the homes are given out anew then.
static u32 images_to_keep(void) { return header_image && image_places <= ANY_PLACES / 4 * 3 ? image_count : 0; }
static void images_back(u32 count) {
    image_count = images_read = count;
    for (u32 n = 1; n <= count; n++) {
        images[n].header = ~0u;
        images[n].once = false;
        for (u32 i = 0; i < images[n].places; i++)
            place_image[images[n].place + i] = (u16)n;
        image_places = images[n].place + images[n].places;
    }
}

// An address of the program in a word that the monitor reads: it adds the distance of the place named in the highest bits.
static u64 any_mark(u64 v) { return tr_image ? (v & 0xffffffffffffULL) | (0x4000ULL | images[tr_image].place) << 48 : v; }
static u64 any_plain(u64 v) { return v >> 60 == 4 ? (u64)((i64)(v << 16) >> 16) : v; }

// Three words: an address of a program that has moved.
static bool any_fits(u64 v) { return v - ANY_ORIGIN - ((u64)images[tr_image].place << 24) < (u64)images[tr_image].places << 24; }
static void any_words(u32 *at, u64 v) {
    const u32 rd = at[0] & 31, off = (u32)(v - ANY_ORIGIN) & 0xffffff;
    at[0] = 0xF9400000u | any_place(v) << 10 | R_HASH << 5 | rd;
    at[1] = 0x91400000u | off >> 12 << 10 | rd << 5 | rd;
    at[2] = 0x91000000u | (off & 0xfff) << 10 | rd << 5 | rd;
}
// The same for any other, as in data that is taken for code: 24 bits at a time, the higher ones where an addition reaches them.
static void any_far(int rd, u64 v) {
    const u32 place = images[tr_image].place;
    const i64 far = (i64)(v - ANY_ORIGIN - ((u64)place << 24));
    const u64 off = (u64)(far < 0 ? -far : far);
    const u32 op = far < 0 ? 0xD1000000u : 0x91000000u, regs = (u32)rd << 5 | (u32)rd;
    E(0xF9400000u | place << 10 | R_HASH << 5 | (u32)rd);
    for (int half = 0; half < 2; half++) {
        const u32 bits = off >> (24 * half) & 0xffffff;
        E(op | 1u << 22 | bits >> 12 << 10 | regs);
        E(op | (bits & 0xfff) << 10 | regs);
        E(0x93C00000u | (u32)rd << 16 | (half ? 40u : 24u) << 10 | regs);
    }
}
bool tr_moves(void) { return tr_image != 0; }
