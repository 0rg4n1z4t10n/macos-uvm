// SPDX-License-Identifier: Apache-2.0
//
// Translations that serve a page of code at any address and at each start, a part of the engine's translate.c (kept.patch includes it there).
//
// macOS draws a program's addresses anew for each process, so the same code runs at another address each time and was translated each time: 17 of the
// 31 s that three builds took. What is written for a block depends on its address in few places: constants made from rip, and branches to the stubs. The first
// translation of a block is noted here with those places, and found by the bytes that it begins with. At another address it's copied and the places are
// filled in, and only its ways out are written as for a new block. All bytes are compared first, as for a block that comes back.
//
// UVM_VMM_ENGINE_MODELS=0 does without, =check translates each block after all and compares.
// UVM_VMM_ENGINE_ORDER=0 lays a page's blocks down as they were first met.
#define MODELS (2u << 20)
#define MODEL_SLOTS (1u << 22)
#define MODEL_WORDS (192u << 20)
#define MODEL_PLACES (48u << 20)
#define MODEL_BYTES (192u << 20)
#define MODEL_MAX 2048 // words of one block
#define MODEL_WAYS 4

enum { PLACE_RIP, PLACE_WORDS, PLACE_CALL, PLACE_JUMP };
typedef struct {
    u64 value; // of the constant, or the stub's address in the first bank
    u32 at, kind;
} Place;

typedef struct {
    u64 rip, begins;
    u32 words_at, places_at, bytes_at, maps_at, exits_at;
    u16 words, places, bytes, maps, exits, read_off, next_off; // next_off: from rip to the end of the last instruction
    u8 avx, falls, ends, cpl;
    u32 next; // of the models that come from one page: a ring
} Model;

typedef struct {
    i32 target; // from rip
    u16 site;
    u8 kind, form;
} ModelExit;

static Model *models;
static u32 *model_slots, *model_words, model_count, model_words_used, model_places_used, model_bytes_used, model_maps_used, model_exits_used;
static Place *model_places;
static u8 *model_bytes;
static PcMap *model_maps;
static ModelExit *model_exits;
static bool models_on, models_check, models_order;
static u64 models_used, models_around, models_wrong;
static const Model *model_taken; // by the last do_translate
static const Model *model_given; // for the next one
#define MODEL_PAGES 65536u
static struct {
    u64 page;
    u32 model;
} model_pages[MODEL_PAGES]; // the newest model used or noted for a page of an address space
static u32 models_read; // of them from the file

static Place places[MODEL_MAX];
static u32 place_count;
static bool places_on, places_bad;
static u32 *places_from;

static void *model_room(u64 bytes) { return mmap(NULL, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0); }

static void models_init(void) {
    const char *how = getenv("UVM_VMM_ENGINE_MODELS");
    models_on = !cfg.no_reuse && !(how && !strcmp(how, "0"));
    models_check = how && !strcmp(how, "check");
    const char *order = getenv("UVM_VMM_ENGINE_ORDER");
    models_order = !order || strcmp(order, "0");
    models_read = model_count = model_words_used = model_places_used = model_bytes_used = model_maps_used = model_exits_used = 0;
    memset(model_pages, 0, sizeof model_pages);
    if (!models_on || models)
        return;
    models = model_room(MODELS * sizeof *models);
    model_slots = model_room(MODEL_SLOTS * sizeof *model_slots);
    model_words = model_room(MODEL_WORDS * 4ULL);
    model_places = model_room(MODEL_PLACES * sizeof *model_places);
    model_bytes = model_room(MODEL_BYTES);
    model_maps = model_room(MODEL_PLACES * sizeof *model_maps);
    model_exits = model_room(MODEL_PLACES * sizeof *model_exits);
}

static void place_note(u32 kind, u64 value) {
    if (!places_on)
        return;
    if (place_count == MODEL_MAX) {
        places_bad = true;
        return;
    }
    places[place_count++] = (Place){value, (u32)(tr_cc - places_from), kind};
}

static inline bool rip_good(u64 v) { return v >> 47 == 0 || v >> 47 == 0x1ffff; }

// movz, movk, movk from the lowest part up, or in the kernel's half movn, movk, movk from the highest down; the register stays.
static void words_rip(u32 *at, u64 v) {
    if (tr_image) {
        any_words(at, v);
        return;
    }
    const bool high = v >> 63;
    for (int i = 0; i < 3; i++) {
        const int part = high ? 2 - i : i;
        const u32 h = (u32)(v >> (16 * part)) & 0xffff;
        at[i] = (at[i] & 31) | (high && !i ? 0x92800000u : high || i ? 0xF2800000u : 0xD2800000u) | (u32)part << 21 | (high && !i ? h ^ 0xffff : h) << 5;
    }
}

void movimm_rip(int rd, u64 v) {
    if (tr_image && !any_fits(v)) {
        places_bad = true;
        any_far(rd, v);
        return;
    }
    if (!tr_image && (!places_on || !rip_good(v))) {
        places_bad = true;
        movimm(rd, v);
        return;
    }
    place_note(PLACE_RIP, v);
    for (int i = 0; i < 3; i++)
        E((u32)rd);
    words_rip(tr_cc - 3, v);
}

void words_of_rip(u64 v) {
    place_note(PLACE_WORDS, v);
    v = any_mark(v);
    E((u32)v);
    E((u32)(v >> 32));
}

// To the copy of a stub in reach. ADDRESS is that of the first bank's.
void to_stub(bool call, u64 address) {
    place_note(call ? PLACE_CALL : PLACE_JUMP, address);
    int words = (int)((i64)(STUB(address) - tr_cc_va(tr_cc)) / 4);
    if (call)
        bl_rel(words);
    else
        b_rel(words);
}

// The first 32 bytes, or up to the page's end, and where in the page.
static u64 model_begins(u64 gpa) {
    const u8 *at = ram_at(gpa);
    u32 offset = gpa & 0xfff, left = 4096 - offset;
    u64 h = offset + 1, v;
    for (u32 i = 0; i < 32 && i + 8 <= left; i += 8) {
        memcpy(&v, at + i, 8);
        h = (h ^ v) * 0x9E3779B97F4A7C15ULL;
        h ^= h >> 29;
    }
    return h;
}
static u32 *model_slot(u64 begins, u32 way) { return &model_slots[(begins * 0x9E3779B97F4A7C15ULL >> 43 ^ way) & (MODEL_SLOTS - 1)]; }

// The words from START on, as a new translation at RIP would write them; with that, the exits as pend[] has them.
static u32 *model_copy(const Model *m, u64 rip, u32 *start) {
    const u64 moved = rip - m->rip;
    memcpy(start, model_words + m->words_at, m->words * 4u);
    for (const Place *p = model_places + m->places_at, *end = p + m->places; p < end; p++) {
        u32 *at = start + p->at;
        const u64 v = p->value + moved;
        if (p->kind == PLACE_RIP)
            words_rip(at, v);
        else if (p->kind == PLACE_WORDS) {
            at[0] = (u32)any_mark(v);
            at[1] = (u32)(any_mark(v) >> 32);
        } else
            *at = (p->kind == PLACE_CALL ? 0x94000000u : 0x14000000u) | ((u32)((i64)(STUB(p->value) - tr_cc_va(at)) / 4) & 0x3ffffff);
    }
    return start + m->words;
}

static void model_exits_of(const Model *m, u64 rip, u32 *start) {
    pend_count = 0;
    for (const ModelExit *e = model_exits + m->exits_at, *end = e + m->exits; e < end; e++)
        add_pending(start + e->site, rip + (u64)(i64)e->target, e->kind, e->form);
}

static const Model *model_at(u32 it, u64 begins, u64 gpa, u64 rip, int cpl) {
    if (!it)
        return NULL;
    const Model *m = &models[it - 1];
    if (m->begins != begins || m->avx != tr_has_avx || m->cpl != (cpl | guess_block << 7) || (rip ^ m->rip) & 0xfff || memcmp(ram_at((gpa & ~0xfffULL) + m->read_off), model_bytes + m->bytes_at, m->bytes))
        return NULL;
    for (const Place *p = model_places + m->places_at, *end = p + m->places; p < end; p++)
        if ((p->kind <= PLACE_WORDS && (p->value ^ (p->value + (rip - m->rip))) >> 47) || (p->kind == PLACE_RIP && tr_image && !any_fits(p->value + (rip - m->rip))))
            return NULL;
    return m;
}

static const Model *model_find(u64 gpa, u64 rip, int cpl) {
    if (gpa >= cfg.ram_size)
        return NULL;
    const u64 begins = model_begins(gpa);
    const Model *m = NULL;
    for (u32 way = 0; way < MODEL_WAYS && !m; way++)
        m = model_at(*model_slot(begins, way), begins, gpa, rip, cpl);
    return m;
}

// So that a page's other blocks can be found from any of them.
static void model_joins(u32 idx, u32 key, u64 rip, bool made) {
    const u64 page = (rip >> 12) << 28 ^ key ^ 1;
    const u32 at = (u32)(page * 0x9E3779B97F4A7C15ULL >> 48);
    if (made && model_pages[at].page == page) {
        Model *other = &models[model_pages[at].model];
        models[idx].next = other->next;
        other->next = idx;
    }
    model_pages[at].page = page;
    model_pages[at].model = idx;
}

// Before the ways out are written, which later get other targets. What reaches a page's end depends on the page behind it, and whether the block may go on there.
static void model_note(u32 key, int cpl, u64 gpa, u64 rip, const u32 *start, u32 maps_at, u32 maps, u64 next, bool falls, bool ends) {
    const u64 page_end = (rip & ~0xfffULL) + 4096, lo = fetch_lo, hi = fetch_hi;
    const u32 words = (u32)(tr_cc - start);
    if (places_bad || words > MODEL_MAX || gpa >= cfg.ram_size || lo < (rip & ~0xfffULL) || lo >= hi || hi > page_end || (falls && next > page_end - 15) || model_count == MODELS || model_words_used + words > MODEL_WORDS ||
        model_places_used + place_count > MODEL_PLACES || model_bytes_used + 4096 > MODEL_BYTES || model_maps_used + maps > MODEL_PLACES || model_exits_used + (u32)pend_count > MODEL_PLACES)
        return;
    Model *m = &models[model_count];
    *m = (Model){
        .rip = rip, .begins = model_begins(gpa), .words_at = model_words_used, .places_at = model_places_used, .bytes_at = model_bytes_used, .maps_at = model_maps_used,
        .exits_at = model_exits_used, .words = (u16)words, .places = (u16)place_count, .bytes = (u16)(hi - lo), .maps = (u16)maps, .exits = (u16)pend_count,
        .read_off = (u16)(lo & 0xfff), .next_off = (u16)(next - rip), .avx = tr_has_avx, .cpl = (u8)(cpl | guess_block << 7), .falls = falls, .ends = ends,
    };
    for (int i = 0; i < pend_count; i++) {
        const i64 target = (i64)(pend[i].target - rip);
        if (target != (i32)target)
            return;
        model_exits[model_exits_used + (u32)i] = (ModelExit){(i32)target, (u16)(pend[i].site - start), (u8)pend[i].kind, (u8)pend[i].form};
    }
    memcpy(model_words + model_words_used, start, words * 4u);
    memcpy(model_places + model_places_used, places, place_count * sizeof *places);
    memcpy(model_bytes + model_bytes_used, ram_at((gpa & ~0xfffULL) + (lo & 0xfff)), hi - lo);
    memcpy(model_maps + model_maps_used, pc_map + maps_at, maps * sizeof *pc_map);
    model_words_used += words;
    model_places_used += place_count;
    model_bytes_used += (u32)(hi - lo);
    model_maps_used += maps;
    model_exits_used += (u32)pend_count;
    m->next = model_count;
    model_joins(model_count, key, rip, true);
    model_count++;
    u32 way = 0;
    while (way < MODEL_WAYS && *model_slot(m->begins, way))
        way++;
    *model_slot(m->begins, way < MODEL_WAYS ? way : model_count % MODEL_WAYS) = model_count;
}

static void model_compare(const Model *m, u64 rip, u32 *start, u32 maps_at, u32 maps, u64 next, bool falls, bool ends) {
    static u32 made[MODEL_MAX];
    static Pending exits[MAX_PENDING];
    const u32 words = (u32)(tr_cc - start);
    const int count = pend_count;
    bool same = words == m->words && maps == m->maps && next == rip + m->next_off && falls == m->falls && ends == m->ends && count == m->exits &&
                !memcmp(pc_map + maps_at, model_maps + m->maps_at, maps * sizeof *pc_map);
    models_used++;
    if (same) {
        memcpy(made, start, words * 4u);
        memcpy(exits, pend, (size_t)count * sizeof *pend);
        model_copy(m, rip, start);
        model_exits_of(m, rip, start);
        same = !memcmp(made, start, words * 4u);
        for (int i = 0; i < count; i++)
            same = same && exits[i].site == pend[i].site && exits[i].target == pend[i].target && exits[i].kind == pend[i].kind && exits[i].form == pend[i].form;
        memcpy(start, made, words * 4u);
        memcpy(pend, exits, (size_t)count * sizeof *pend);
    }
    if (!same && models_wrong++ < 20)
        fprintf(stderr, "engine: the model of 0x%llx isn't what its translation at 0x%llx is, %u and %u words\n", (unsigned long long)m->rip, (unsigned long long)rip, m->words, words);
}
