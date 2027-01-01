// SPDX-License-Identifier: Apache-2.0
//
// Translations kept between starts, a part of the engine's translate.c (kept.patch includes it there).
//
// tr_kept_save writes the first part of the code cache to a file: the kernel's and the system libraries' blocks, with
// what the translator knows of each. The next start reads the file and takes every block in it for one that has died.
// The translator brings a dead block back when the guest's bytes are what they were, and that check is all that a kept
// block has to pass: a file from another kernel costs its reading and nothing else. When one block comes back, the
// others of its page do too, so that a page costs one stop of the guest.
//
// The code is as it was made, at its old place in the cache, and branches from block to block stay: into a block that
// hasn't come back they end in the trap of a dead block.
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <sys/stat.h>
#include <unistd.h>

#define KEPT_MAGIC 0x31647065736d7675ULL
#define KEPT_HEADS (1u << 18)
#define KEPT_DOMAINS 4096u
#define KEPT_ALIGN 16384ULL

typedef struct {
    u64 magic, settings;
    u64 blocks, code_words, maps, copies, islands[2], reasons, reason_bytes;
    u32 block_size, images;
} KeptHeader;

static u32 kept_count; // blocks that came from the file: the first ones of the first part
static u32 *kept_head, *kept_next; // by x86 page: block index + 1
static u32 *kept_domain; // of each block, an index into these
static u32 kept_was[KEPT_DOMAINS], kept_is[KEPT_DOMAINS]; // the key that a domain had, and the one it was found under
static u32 kept_domains;
// Blocks of a page that belong together have the key they had then in kept_domain, and a ring: kept_ring leads from each to the next. By address: kept_at, kept_next.
static u32 *kept_at, *kept_ring;
// The key that a page's blocks came back under. They lead to each other without asking, so none of them may come back for another page that has the same bytes only there.
static u32 *kept_page;
static u64 kept_ms;

static inline u32 kept_slot(u64 rip) { return (u32)((rip >> 12) * 0x9E3779B97F4A7C15ULL >> 46) & (KEPT_HEADS - 1); }

static u64 kept_sum(u64 h, const void *data, size_t n) {
    for (const u8 *p = data; n--; p++)
        h = (h ^ *p) * 0x100000001b3ULL;
    return h;
}

// Whatever decides, beside the guest's bytes, how a block is written.
static u64 kept_settings(void) {
    const u8 set[] = {
        cfg.precise_flags, cfg.has_tzcnt_lzcnt, cfg.hybrid, cfg.keep_kernel_tables, cfg.no_bulk_rep, cfg.no_return_prediction, cfg.all_flags_live,
        cfg.profile_shift_helpers, cfg.inline_shr8, cfg.page_rep, cfg.recip_tables, ctx_ptr->vcpu_count > 1, ctx_ptr->clts_on_host != 0,
        ctx_ptr->fpcr_merges_scalar != 0, (u8)tr_dense, header_image != NULL,
    };
    u64 h = kept_sum(0xcbf29ce484222325ULL, TR_BUILD, sizeof TR_BUILD);
    h = kept_sum(h, set, sizeof set);
    return kept_sum(h, cfg.priv + OFF_STUBS, 4096);
}

static inline u32 kept_place(u64 rip) { return (u32)(rip * 0x9E3779B97F4A7C15ULL >> 46) & (KEPT_HEADS - 1); }

static void kept_forget(void) { kept_count = 0; }

// Code that the file has belongs to its page from the first process on.
static bool kept_wants(u64 rip) {
    for (u32 it = kept_count ? kept_at[kept_place(rip)] : 0; it; it = kept_next[it - 1])
        if (hblocks[it - 1].rip == rip)
            return true;
    return false;
}

// The code of a process that has ended comes back for the next one under the same view, page by page like the file's. By page and view: the
// newest blocks of the second part, AGAIN_LOOK of them at most, so that a page which is written over and over doesn't cost more each time.
#define AGAIN_LOOK 64
static u32 *again_head, *again_next;

static inline u32 again_slot(u32 key, u64 rip) { return kept_slot(rip ^ (u64)key << 40); }

static void again_note(u32 idx) {
    if (idx < BLOCKS_MAX || cfg.no_reuse)
        return;
    if (!again_head) {
        again_head = calloc(KEPT_HEADS, sizeof(u32));
        again_next = calloc(BLOCKS_MAX_1, sizeof(u32));
    }
    u32 *head = &again_head[again_slot((u32)hblocks[idx].view, hblocks[idx].rip)];
    again_next[idx - BLOCKS_MAX] = *head;
    *head = idx + 1;
}

static void again_forget(void) {
    if (again_head)
        memset(again_head, 0, KEPT_HEADS * sizeof(u32));
}

static void again_neighbours(u32 key, int cpl, u64 rip) {
    if (!again_head || key & KEY_DOMAIN)
        return;
    HostBlock *asked = last_tr_block;
    u32 it = again_head[again_slot(key, rip)];
    for (int look = 0; it && look < AGAIN_LOOK; look++, it = again_next[it - 1 - BLOCKS_MAX]) {
        HostBlock *hb = &hblocks[it - 1];
        TrResult other = {0};
        if (!hb->dead || (u32)hb->view != key || (hb->rip ^ rip) >> 12 || map_find((int)key, hb->rip))
            continue;
        dead_slots[dead_slot(key, hb->rip)] = it;
        if (reuse_dead_block(key, cpl, hb->rip, &other))
            stats.again_neighbours++;
    }
    last_tr_block = asked;
}

// The file's parts, in their order. Each begins at a multiple of KEPT_ALIGN.
typedef struct {
    void *at;
    u64 bytes;
} KeptPart;

static int kept_parts(const KeptHeader *h, KeptPart *part) {
    u32 *stubs[2] = {cc_base + (OFF_STUBS - OFF_CC) / 4, cc_base + (OFF_STUBS_0B - OFF_CC) / 4};
    u32 *from = cc_base, *end = cc_base + h->code_words;
    int n = 0;
    for (int i = 0; i < 2 && from < end; i++) {
        u32 *to = end < stubs[i] ? end : stubs[i];
        part[n++] = (KeptPart){from, (u64)(to - from) * 4};
        part[n++] = (KeptPart){stubs[i] + 1024, h->islands[i] * 4};
        from = stubs[i] + STUBS_BYTES / 4;
    }
    if (from < end)
        part[n++] = (KeptPart){from, (u64)(end - from) * 4};
    part[n++] = (KeptPart){hblocks, h->blocks * sizeof(HostBlock)};
    part[n++] = (KeptPart){block_table, h->blocks * sizeof(BlockEntry)};
    part[n++] = (KeptPart){pc_map, h->maps * sizeof(PcMap)};
    part[n++] = (KeptPart){read_copies, h->copies};
    part[n++] = (KeptPart){images + 1, h->images * sizeof *images};
    return n;
}

static u64 kept_room(u64 bytes) { return (bytes + KEPT_ALIGN - 1) & ~(KEPT_ALIGN - 1); }

static bool kept_io(int fd, bool out, void *at, u64 bytes, u64 *offset) {
    for (u64 done = 0; done < bytes;) {
        ssize_t n = out ? pwrite(fd, (u8 *)at + done, bytes - done, (off_t)(*offset + done)) : pread(fd, (u8 *)at + done, bytes - done, (off_t)(*offset + done));
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0)
            return false;
        done += (u64)n;
    }
    *offset += kept_room(bytes);
    return true;
}

// Several threads read the parts: what takes the time is the first touch of all that memory.
#define KEPT_PIECE (4u << 20)
#define KEPT_READERS 6
typedef struct {
    int fd;
    KeptPart *piece;
    u64 *offset;
    u32 count, next;
    bool failed;
} KeptRead;

static void *kept_reader(void *of) {
    KeptRead *r = of;
    for (u32 i; (i = __atomic_fetch_add(&r->next, 1, __ATOMIC_RELAXED)) < r->count;) {
        KeptPart *p = &r->piece[i];
        u64 offset = r->offset[i];
        if (!kept_io(r->fd, false, p->at, p->bytes, &offset))
            __atomic_store_n(&r->failed, true, __ATOMIC_RELAXED);
        if ((u32 *)p->at >= cc_base && (u8 *)p->at < (u8 *)cc_base + cc_limit[0])
            sys_icache_invalidate(p->at, p->bytes);
    }
    return NULL;
}

static bool kept_read(int fd, const KeptPart *part, int parts, u64 bytes, u64 offset) {
    KeptRead r = {.fd = fd};
    u64 most = bytes / KEPT_PIECE + (u64)parts;
    pthread_t thread[KEPT_READERS];
    int threads = 0;
    r.piece = malloc(most * sizeof *r.piece);
    r.offset = malloc(most * sizeof *r.offset);
    for (int i = 0; i < parts; offset += kept_room(part[i++].bytes))
        for (u64 done = 0; done < part[i].bytes; done += KEPT_PIECE) {
            u64 left = part[i].bytes - done;
            r.piece[r.count] = (KeptPart){(u8 *)part[i].at + done, left < KEPT_PIECE ? left : KEPT_PIECE};
            r.offset[r.count++] = offset + done;
        }
    while (threads < KEPT_READERS && (u32)threads + 1 < r.count && !pthread_create(&thread[threads], NULL, kept_reader, &r))
        threads++;
    kept_reader(&r);
    while (threads)
        pthread_join(thread[--threads], NULL);
    free(r.piece);
    free(r.offset);
    return !r.failed;
}

static bool kept_fits(const KeptHeader *h) {
    return h->blocks <= BLOCKS_MAX / 4 * 3 && h->code_words * 4 <= cc_limit[0] / 4 * 3 && h->maps <= PCMAP_ENTRIES / 4 * 3 && h->copies <= READ_COPY_BYTES / 8 * 3;
}

// Before the first translation. True if there is something to come back.
static bool kept_load(void) {
    const u64 began = mach_absolute_time();
    KeptHeader h;
    KeptPart part[12];
    struct stat st;
    u64 offset = 0;
    int fd = open(kept_path, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return false;
    bool good = kept_io(fd, false, &h, sizeof h, &offset) && h.magic == KEPT_MAGIC && h.settings == kept_settings() && h.block_size == sizeof(HostBlock) &&
                kept_fits(&h) && h.islands[0] * 4 <= STUBS_BYTES - 4096 && h.islands[1] * 4 <= STUBS_BYTES - 4096 && h.reasons <= 4096 && h.images <= ANY_PLACES && h.reason_bytes <= 1 << 20 &&
                !hblock_count[0] && !fstat(fd, &st) && !cfg.no_reuse;
    char *reasons = good ? malloc(h.reason_bytes + 1) : NULL;
    int parts = good ? kept_parts(&h, part) : 0;
    u64 size = good ? kept_room(sizeof h) + kept_room(h.reason_bytes) : 0;
    for (int i = 0; i < parts; i++)
        size += kept_room(part[i].bytes);
    good = good && (u64)st.st_size == size; // before anything of it is in the cache
    good = good && kept_io(fd, false, reasons, h.reason_bytes, &offset) && kept_read(fd, part, parts, size, offset);
    close(fd);
    if (!good) {
        free(reasons);
        return false;
    }
    reasons[h.reason_bytes] = 0;
    images_back(h.images);
    for (char *r = reasons; stop_reason_count < h.reasons; r += strlen(r) + 1)
        stop_reasons[stop_reason_count++] = r;

    kept_head = calloc(KEPT_HEADS, sizeof(u32));
    kept_next = malloc((h.blocks + 1) * sizeof(u32));
    kept_domain = malloc((h.blocks + 1) * sizeof(u32));
    kept_at = calloc(KEPT_HEADS, sizeof(u32));
    kept_ring = malloc((h.blocks + 1) * sizeof(u32));
    kept_page = calloc(h.blocks + 1, sizeof(u32));
    const u32 pages = 1u << 20;
    u32 *newest = calloc(pages, 2 * sizeof(u32)); // of each page: its key, and its newest block + 1
    kept_domains = 0;
    memset(kept_is, 0, sizeof kept_is);
    u32 last = 0;
    for (u32 i = 0; i < h.blocks; i++) {
        HostBlock *hb = &hblocks[i];
        hblock_entry_words[i] = hb->entry_word;
        kept_domain[i] = ~0u;
        if (!hb->read_bytes)
            continue;
        if (KEY_IS_PAGE(hb->view)) {
            u32 p = (u32)hb->view * 0x9E3779B9u >> 12, tried = 0;
            for (; newest[p * 2] && newest[p * 2] != hb->view && tried < pages; p = (p + 1) & (pages - 1))
                tried++;
            if (tried == pages)
                continue;
            kept_domain[i] = hb->view;
            kept_ring[i] = i + 1;
            if (newest[p * 2]) {
                u32 before = newest[p * 2 + 1] - 1;
                kept_ring[i] = kept_ring[before];
                kept_ring[before] = i + 1;
            }
            newest[p * 2] = hb->view;
            newest[p * 2 + 1] = i + 1;
            u32 *at = &kept_at[kept_place(hb->rip)];
            kept_next[i] = *at;
            *at = i + 1;
            continue;
        }
        if (last >= kept_domains || kept_was[last] != hb->view)
            for (last = 0; last < kept_domains && kept_was[last] != hb->view;)
                last++;
        if (last == KEPT_DOMAINS) {
            last = 0;
            continue;
        }
        if (last == kept_domains)
            kept_was[kept_domains++] = hb->view;
        kept_domain[i] = last;
        u32 *head = &kept_head[kept_slot(hb->rip)];
        kept_next[i] = *head;
        *head = i + 1;
    }
    free(newest);
    hblock_count[0] = kept_count = (u32)h.blocks;
    ctx_ptr->block_count = h.blocks;
    pc_map_used[0] = (u32)h.maps;
    read_copied[0] = (u32)h.copies;
    cc_cursor[0] = cc_zeroed_to[0] = cc_dirty_end[0] = cc_base + h.code_words;
    ways_forget(0);
    island_cursor[0] += h.islands[0];
    island_cursor[1] += h.islands[1];
    kept_ms = (mach_absolute_time() - began) / 24000;
    return true;
}

static bool kept_back(u32 it, u32 key, int cpl, TrResult *res) {
    HostBlock *hb = &hblocks[it - 1];
    hb->view = block_table[it - 1].key = key;
    dead_slots[dead_slot(key, hb->rip)] = it;
    return reuse_dead_block(key, cpl, hb->rip, res);
}

// Those of back_list that lie in the page of rip. Nearly all the time goes into waiting for memory, so it is asked for ahead.
static u32 back_list[BACK_MOST];

static void kept_neighbours(u32 key, int cpl, u64 rip, u32 n) {
    u32 near = 0;
    for (u32 i = 0; i < n; i++)
        __builtin_prefetch(&hblocks[back_list[i] - 1]);
    for (u32 i = 0; i < n; i++) {
        HostBlock *hb = &hblocks[back_list[i] - 1];
        if (!hb->dead || (hb->rip ^ rip) >> 12)
            continue;
        back_list[near++] = back_list[i];
        __builtin_prefetch(read_copies + hb->read_copy);
        __builtin_prefetch(cc_base + hb->entry_word, 1);
        __builtin_prefetch(&block_map[map_hash((int)key, hb->rip)], 1);
    }
    back_batch = true;
    for (u32 i = 0; i < near; i++) {
        HostBlock *hb = &hblocks[back_list[i] - 1];
        TrResult other = {0};
        if (map_find((int)key, hb->rip) || !kept_back(back_list[i], key, cpl, &other))
            continue;
        stats.kept_neighbours++;
        census(1, hb);
    }
    back_batch = false;
    back_shown(key);
}

// The same for a page of a program. Another program's page can have been at this address too: the bytes tell.
static bool kept_reuse_page(u32 key, int cpl, u64 rip, TrResult *res) {
    u32 found = kept_at[kept_place(rip)];
    for (; found; found = kept_next[found - 1]) {
        HostBlock *hb = &hblocks[found - 1];
        if (hb->rip != rip || !hb->dead || (kept_page[found - 1] && kept_page[found - 1] != key))
            continue;
        const int was = hb->view;
        if (kept_back(found, key, cpl, res))
            break;
        if (!kept_page[found - 1])
            hb->view = block_table[found - 1].key = (u32)was;
    }
    if (!found)
        return false;
    if (!kept_page[found - 1]) {
        u32 it = found;
        do
            kept_page[it - 1] = key;
        while ((it = kept_ring[it - 1]) != found);
    }
    HostBlock *asked = &hblocks[found - 1];
    for (u32 it = kept_ring[found - 1]; it != found;) {
        u32 n = 0;
        for (; it != found && n < BACK_MOST; it = kept_ring[it - 1])
            back_list[n++] = it;
        kept_neighbours(key, cpl, rip, n);
    }
    stats.kept_asked++;
    census(1, asked);
    last_tr_block = asked;
    return true;
}

// A block of the file for this address, and with it the others of its page that still hold.
static bool kept_reuse(u32 key, int cpl, u64 rip, TrResult *res) {
    if (kept_count && KEY_IS_PAGE(key))
        return kept_reuse_page(key, cpl, rip, res);
    if (!kept_count || !(key & KEY_DOMAIN))
        return false;
    u32 found = 0, page = kept_head[kept_slot(rip)];
    for (int same = 1; same >= 0 && !found; same--) { // first a domain known to be this one, or which has its old key
        for (u32 it = page; it && !found; it = kept_next[it - 1]) {
            HostBlock *hb = &hblocks[it - 1];
            u32 d = kept_domain[it - 1];
            if (hb->rip != rip || !hb->dead || d == ~0u || (kept_is[d] ? kept_is[d] : same ? kept_was[d] : key) != key)
                continue;
            hb->view = block_table[it - 1].key = key;
            dead_slots[dead_slot(key, rip)] = it;
            if (reuse_dead_block(key, cpl, rip, res)) {
                kept_is[d] = key;
                found = it;
            }
        }
        if (cpl == 0) // the kernel's tables are at the same place in each start
            break;
    }
    if (!found)
        return false;
    HostBlock *asked = &hblocks[found - 1];
    for (u32 it = page; it;) {
        u32 n = 0;
        for (; it && n < BACK_MOST; it = kept_next[it - 1])
            if (kept_domain[it - 1] == kept_domain[found - 1])
                back_list[n++] = it;
        kept_neighbours(key, cpl, rip, n);
    }
    stats.kept_asked++;
    census(1, asked);
    last_tr_block = asked;
    return true;
}

// The models have a file of their own beside the other, which is mapped, not read: only what is used of it costs anything. New ones go behind.
typedef struct {
    u64 magic, settings;
    u32 count, words, places, bytes, maps, exits;
} ModelsHeader;

static int models_parts(const ModelsHeader *h, KeptPart *part) {
    int n = 0;
    part[n++] = (KeptPart){models, (u64)h->count * sizeof *models};
    part[n++] = (KeptPart){model_slots, MODEL_SLOTS * sizeof *model_slots};
    part[n++] = (KeptPart){model_words, (u64)h->words * 4};
    part[n++] = (KeptPart){model_places, (u64)h->places * sizeof *model_places};
    part[n++] = (KeptPart){model_bytes, h->bytes};
    part[n++] = (KeptPart){model_maps, (u64)h->maps * sizeof *model_maps};
    part[n++] = (KeptPart){model_exits, (u64)h->exits * sizeof *model_exits};
    return n;
}

static u64 models_settings(void) { return kept_sum(kept_settings(), (u32[]){sizeof(Model), sizeof(Place), sizeof(ModelExit), sizeof(PcMap), MODEL_SLOTS}, 20); }

static void models_name(char *name, size_t n, const char *path) { snprintf(name, n, "%s.models", path); }

static void models_load(void) {
    char name[1024];
    ModelsHeader h;
    KeptPart part[8];
    struct stat st;
    u64 offset = 0;
    models_name(name, sizeof name, kept_path);
    int fd = models_on && !model_count ? open(name, O_RDONLY | O_CLOEXEC) : -1;
    if (fd < 0)
        return;
    bool good = kept_io(fd, false, &h, sizeof h, &offset) && h.magic == KEPT_MAGIC && h.settings == models_settings() && h.count <= MODELS && h.words <= MODEL_WORDS &&
                h.places <= MODEL_PLACES && h.bytes <= MODEL_BYTES && h.maps <= MODEL_PLACES && h.exits <= MODEL_PLACES && !fstat(fd, &st);
    int parts = good ? models_parts(&h, part) : 0;
    u64 size = offset;
    for (int i = 0; i < parts; i++)
        size += kept_room(part[i].bytes);
    good = good && (u64)st.st_size == size;
    for (int i = 0; good && i < parts; offset += kept_room(part[i++].bytes))
        if (part[i].bytes && mmap(part[i].at, kept_room(part[i].bytes), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, (off_t)offset) == MAP_FAILED)
            good = models_on = false;
    close(fd);
    if (!good)
        return;
    models_read = model_count = h.count;
    model_words_used = h.words;
    model_places_used = h.places;
    model_bytes_used = h.bytes;
    model_maps_used = h.maps;
    model_exits_used = h.exits;
}

static bool models_save(const char *path);
// Once a tenth of them is new.
void tr_models_save(const char *path) {
    if (!models_read || model_count > models_read + models_read / 10 + 1000)
        models_save(path);
}

static bool models_save(const char *path) {
    char name[1024], made[1040];
    ModelsHeader h = {KEPT_MAGIC, models_settings(), model_count, model_words_used, model_places_used, model_bytes_used, model_maps_used, model_exits_used};
    KeptPart part[8];
    u64 offset = 0;
    if (!models_on || model_count == models_read)
        return true;
    models_name(name, sizeof name, path);
    snprintf(made, sizeof made, "%s.%d", name, (int)getpid());
    int fd = open(made, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    bool good = fd >= 0 && kept_io(fd, true, &h, sizeof h, &offset);
    for (int i = 0, n = models_parts(&h, part); good && i < n; i++)
        good = kept_io(fd, true, part[i].at, part[i].bytes, &offset);
    good = good && ftruncate(fd, (off_t)offset) == 0;
    good = fd >= 0 && close(fd) == 0 && good && rename(made, name) == 0;
    if (!good)
        unlink(made);
    return good;
}

void tr_kept(const char *path) {
    free(kept_path);
    kept_path = path ? strdup(path) : NULL;
    kept_asked = false;
}

// Not if the next start would refuse it, or with UVM_VMM_ENGINE_CODE=0: the models do alone then.
bool tr_kept_save(const char *path) {
    const char *code = getenv("UVM_VMM_ENGINE_CODE");
    KeptHeader h = {
        .magic = KEPT_MAGIC, .settings = kept_settings(), .block_size = sizeof(HostBlock), .blocks = hblock_count[0], .code_words = (u64)(way_end[0] - cc_base),
        .maps = pc_map_used[0], .copies = read_copied[0], .reasons = stop_reason_count, .images = images_to_keep(),
        .islands = {(u64)(island_cursor[0] - cc_base) - (OFF_STUBS - OFF_CC + 4096) / 4, (u64)(island_cursor[1] - cc_base) - (OFF_STUBS_0B - OFF_CC + 4096) / 4},
    };
    KeptPart part[12];
    fprintf(stderr, "engine: %llu blocks of %llu MB to keep\n", (unsigned long long)h.blocks, (unsigned long long)h.code_words >> 18);
    if (!kept_fits(&h) || (code && !strcmp(code, "0"))) {
        unlink(path);
        tr_models_save(path);
        return true;
    }
    tag_ways_back();
    for (u32 i = 0; i < hblock_count[0]; i++) {
        HostBlock *hb = &hblocks[i];
        u32 *entry = cc_base + hb->entry_word;
        if (!hb->dead)
            *entry = WORD_DEAD;
        else if (*entry != WORD_DEAD)
            hb->read_bytes = 0;
        if (KEY_MOVES(hb->view) && !h.images)
            hb->read_bytes = 0;
        hb->dead = true;
        hb->on_frame = hb->on_page = hb->on_view = false;
    }
    char *reasons = NULL;
    size_t reason_bytes = 0;
    FILE *text = open_memstream(&reasons, &reason_bytes);
    if (!text)
        return false;
    for (u32 i = 0; i < stop_reason_count; i++)
        fwrite(stop_reasons[i], 1, strlen(stop_reasons[i]) + 1, text);
    fclose(text);
    h.reason_bytes = reason_bytes;

    char made[1024];
    u64 offset = 0;
    snprintf(made, sizeof made, "%s.%d", path, (int)getpid());
    int fd = open(made, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    bool good = fd >= 0 && kept_io(fd, true, &h, sizeof h, &offset) && kept_io(fd, true, reasons, reason_bytes, &offset);
    for (int i = 0, n = kept_parts(&h, part); good && i < n; i++)
        good = kept_io(fd, true, part[i].at, part[i].bytes, &offset);
    good = good && ftruncate(fd, (off_t)offset) == 0;
    good = fd >= 0 && close(fd) == 0 && good && rename(made, path) == 0;
    if (!good)
        unlink(made);
    free(reasons);
    return models_save(path) && good;
}

static u64 alone_why[6]; // shared.h
static u32 census_of[2][60][4]; // came back, second, whose
static u64 census_from;

static void census(int back, const HostBlock *hb) {
    u64 now = mach_absolute_time();
    if (!census_from)
        census_from = now;
    u64 second = (now - census_from) / 24000000;
    census_of[back][second < 60 ? second : 59][hb->rip >> 47 ? 0 : KEY_IS_PAGE(hb->view) ? 2 : (u32)hb->view & KEY_DOMAIN ? 1 : 3]++;
}

void tr_census(void) {
    fprintf(stderr, "engine: of %llu instructions translated %llu keep PF and %llu AF, %llu and %llu ask for them\n", (unsigned long long)flags_kept[0], (unsigned long long)flags_kept[1],
            (unsigned long long)flags_kept[2], (unsigned long long)flags_read[0], (unsigned long long)flags_read[1]);
    fprintf(stderr, "engine: %u models of blocks, %u of them from the file, used %llu times, %llu of them with a page's first, %llu wrong\n", model_count, models_read, (unsigned long long)models_used, (unsigned long long)models_around, (unsigned long long)models_wrong);
    if (kept_ms)
        fprintf(stderr, "engine: the last start's %u blocks read in %llu ms\n", kept_count, (unsigned long long)kept_ms);
    fprintf(stderr, "engine: %llu returns from a fault or an interrupt went on in the middle of a block\n", (unsigned long long)((ViewHashes *)(cfg.priv + OFF_HASH_LENT))->resumed);
    fprintf(stderr, "engine: %llu stores to page tables done without the lock\n", (unsigned long long)((ViewHashes *)(cfg.priv + OFF_HASH_LENT))->filled);
    fprintf(stderr, "engine: %llu calls and %llu jumps to another page looked up or checked on their way, %u words lead to a check\n", (unsigned long long)stats.call_tails, (unsigned long long)stats.jump_tails, tag_way_count);
    fprintf(stderr, "engine: pages asked for that others have elsewhere: %llu found at home, %llu not, %llu of no program that was found, %llu without room; %u programs, %u of them met again from the last start, %llu distances noted, %llu times after another program\n", (unsigned long long)anywhere_given, (unsigned long long)anywhere_not, (unsigned long long)anywhere_unknown, (unsigned long long)anywhere_full, image_count, images_met,
            (unsigned long long)anywhere_distances, (unsigned long long)anywhere_again);
    fprintf(stderr, "engine: %llu blocks of shared pages found inside the VM, %llu with another of their page, %llu by the host\n", (unsigned long long)((ViewHashes *)(cfg.priv + OFF_HASH_LENT))->entered,
            (unsigned long long)((ViewHashes *)(cfg.priv + OFF_HASH_LENT))->around,
            (unsigned long long)stats.pages_found);
    fprintf(stderr, "engine: blocks asked for by one address space: %llu of the kernel's kind, %llu that run into another page than the shared one does, %llu not mapped, %llu of a page that it was the first to run, %llu of a page with too many addresses, %llu its first\n",
            (unsigned long long)alone_why[0], (unsigned long long)alone_why[1], (unsigned long long)alone_why[2], (unsigned long long)alone_why[3], (unsigned long long)alone_why[4], (unsigned long long)alone_why[5]);
    const ViewHashes *h = (const ViewHashes *)(cfg.priv + OFF_HASH_LENT);
    for (int n = 0; n < 24; n++) {
        static bool told[256];
        int most = -1;
        u64 sum = 0;
        for (int i = 0; i < 256; i++)
            if (!told[i] && h->stores[i].at && (u64)h->stores[i].count[0] + h->stores[i].count[1] + h->stores[i].count[2] + h->stores[i].count[3] > sum)
                sum = (u64)h->stores[most = i].count[0] + h->stores[i].count[1] + h->stores[i].count[2] + h->stores[i].count[3];
        if (most < 0)
            break;
        told[most] = true;
        const HostBlock *hb = block_at((u32)(cc_host(h->stores[most].at) - cc_base));
        fprintf(stderr, "engine: %llu stores to page tables from the block of 0x%llx: %u entries made, %u taken away, %u changed, %u neither\n", (unsigned long long)sum, (unsigned long long)(hb ? hb->rip : 0),
                h->stores[most].count[0], h->stores[most].count[1], h->stores[most].count[2], h->stores[most].count[3]);
    }
    for (int s = 0; s < 60; s++) {
        const u32 *m = census_of[0][s], *b = census_of[1][s];
        if (m[0] | m[1] | m[2] | m[3] | b[0] | b[1] | b[2] | b[3])
            fprintf(stderr, "engine: second %d: translated %u of the kernel, %u of the shared libraries, %u of pages that programs share, %u of one program; back %u, %u, %u, %u\n", s, m[0], m[1], m[2],
                    m[3], b[0], b[1], b[2], b[3]);
    }
}
