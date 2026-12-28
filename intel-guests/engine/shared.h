// SPDX-License-Identifier: Apache-2.0
//
// One translation of a program's code for all processes that run it, a part of the engine's translate.c (kept.patch includes it there).
//
// The engine gives each address space blocks of its own, but for the kernel and the system's library cache. So a compiler that is started for each file, or by
// four processors at once, is translated over and over. Here a page of code that a second address space reaches in the same frame and at the same
// address gets blocks that belong to the page, not to an address space.
//
// What makes such a block safe:
// - It ends with its page and is made from that page alone. A jump to another page looks the target up in the table of the address space that runs it, since
//   links join only blocks with the same key, and the key says frame and address.
// - A table gets an entry only after its own page tables have led to the frame. When they change, the monitor says so, the entries go (shared_unmap) and the monitor
//   empties the return stacks.
// - A store to the frame kills the blocks for everybody, as before.
#define KEY_PAGE 0x20000000 // then PAGE_WAYS and the frame
#define PAGE_WAYS 4u // addresses at which one frame may be shared
#define PAGE_LAST_START (4096 - 15) // an instruction from here on may run into the next page

typedef struct {
    u64 page; // the address, and 1 once it's shared
    u64 table; // of the first address space there
} PageSeen;
static PageSeen (*page_seen)[PAGE_WAYS];
static u8 *page_entered; // by block: looked up from elsewhere, so the next address space will want it in its table
static u64 page_frame; // of the key that shared_page_key gave last

static void shared_init(void) {
    free(page_seen);
    free(page_entered);
    page_seen = NULL;
    page_entered = NULL;
    if (!cfg.share_pages || !cfg.priv || !stats.invalidation_membership_reliable)
        return;
    page_seen = calloc(cfg.ram_size >> 12, sizeof *page_seen);
    page_entered = calloc(BLOCKS_MAX, 1);
}

static int shared_page_key(u64 cr3, int cpl, u64 rip) {
    if (!page_seen || !page_entered || cpl != 3 || tr_compat || rip >> 47 || (rip & 0xfff) > PAGE_LAST_START)
        return 0;
    u64 gpa, page = rip & ~0xfffULL, table = cr3 & 0x000FFFFFFFFFF000ULL;
    walk_cr3 = cr3;
    walk_cpl = cpl;
    fetch_cache_valid = 0;
    fetch_cache_next = 0;
    if (!fetch_walk(rip, &gpa) || gpa >= cfg.ram_size)
        return 0;
    page_frame = gpa & ~0xfffULL;
    PageSeen *seen = page_seen[gpa >> 12], *room = NULL;
    for (u32 way = 0; way < PAGE_WAYS; way++) {
        if ((seen[way].page & ~1ULL) != page) {
            if (!seen[way].page || (!(seen[way].page & 1) && !(room && !room->page)))
                room = &seen[way];
            continue;
        }
        if (!(seen[way].page & 1) && seen[way].table == table)
            return 0;
        seen[way].page |= 1;
        return KEY_PAGE | (int)(way << 27) | (int)(gpa >> 12);
    }
    if (room)
        *room = (PageSeen){page, table};
    return 0;
}

// The walk that made the key is the block's too: the tables can change in between.
static void shared_page_begin(u32 key, u64 rip) {
    if (!KEY_IS_PAGE(key))
        return;
    fetch_cache_va[0] = rip & ~0xfffULL;
    fetch_cache_gpa[0] = page_frame;
    fetch_cache_valid = 1;
    fetch_cache_next = 1;
}

static bool shared_in_table(u32 idx, int view) { return shared_hash_views[idx][view / 64] >> (view % 64) & 1; }

static bool shared_known(int view, u64 rip) {
    u64 *t = hash_table(view);
    for (u32 h = crc32c64(rip) & (HASH_ENTRIES - 1); t[h * 2]; h = (h + 1) & (HASH_ENTRIES - 1))
        if (t[h * 2] == rip)
            return true;
    return false;
}

// This address space has just reached the page: it gets what the others entered it by, in place of a stop for each.
static void shared_fill(int view, u32 key, u64 rip) {
    if (!stats.invalidation_membership_reliable)
        return;
    for (u32 it = page_head[0][page_slot(rip)]; it;) {
        HostBlock *hb = &hblocks[it - 1];
        u32 next = hb->next_on_page[(hb->rip >> 12 & (PAGE_HEADS - 1)) == page_slot(rip) ? 0 : 1];
        if (!hb->dead && hb->view == key && hb->rip != rip && page_entered[it - 1] && !shared_known(view, hb->rip)) {
            tr_hash_insert(view, hb->rip, tr_cc_va(cc_base + hb->entry_word));
            stats.pages_filled++;
        }
        it = next;
    }
}

// The view's mapping of the block's page has changed.
static void shared_unmap(u32 idx, int view) {
    if (stats.invalidation_membership_reliable && !shared_in_table(idx, view))
        return;
    hash_remove(view, hblocks[idx].rip);
    if (stats.invalidation_membership_reliable)
        shared_hash_views[idx][view / 64] &= ~(1ULL << (view % 64));
}

static void shared_frame_gone(u64 gpa) {
    if (page_seen)
        memset(page_seen[gpa >> 12], 0, sizeof *page_seen);
}
