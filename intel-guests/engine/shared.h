// SPDX-License-Identifier: Apache-2.0
//
// One translation of a program's code for all processes that run it, a part of the engine's translate.c (kept.patch includes it there).
//
// The engine gives each address space blocks of its own, but for the kernel and the system's library cache. So a compiler that is started for each file, or by
// four processors at once, is translated over and over. Here a page of code that a second address space reaches in the same frame and at the same
// address gets blocks that belong to the page, not to an address space.
//
// What makes such a block safe:
// - It ends with its page and is made from that page alone. One that begins in the last 15 bytes may need the next page: it has a key of its own, no block is joined to it, and an
//   address space gets it only after both pages have been looked at. A jump to another page looks the target up in the table of the address space that runs it, since
//   links join only blocks with the same key, and the key says frame and address.
// - A table gets an entry only after its own page tables have led to the frame. When they change, the monitor says so, the entries go (shared_unmap) and the monitor
//   empties the return stacks.
// - A store to the frame kills the blocks for everybody, as before.
#include <sched.h>

#define PAGE_LAST_START (4096 - 15) // an instruction from here on may run into the next page

typedef struct {
    u64 page; // the address, and 1 once it's shared
    u64 table; // of the first address space there
} PageSeen;
static PageSeen (*page_seen)[PAGE_WAYS];
static u8 *page_entered; // by block: looked up from elsewhere, so the next address space will want it in its table
static u64 hash_big_lent; // a bit for each
static bool enter_inside;
static u64 page_frame; // of the key that shared_page_key gave last

static u64 alone_why[6]; // why a program's block was given to one address space, for tr_census

static bool kept_wants(u64 rip);
static void shared_init(void) {
    if (cfg.priv)
        view_hashes()->no_times = !getenv("UVM_VMM_ENGINE_TALLY");
    const char *inside = getenv("UVM_VMM_ENGINE_INSIDE");
    enter_inside = !inside || strcmp(inside, "0");
    hash_big_lent = ~0ULL << HASH_BIG_LENT;
    free(page_seen);
    free(page_entered);
    page_seen = NULL;
    page_entered = NULL;
    if (!cfg.share_pages || !cfg.priv || cfg.ram_size > 1ULL << (12 + PAGE_WAY_SHIFT) || !stats.invalidation_membership_reliable)
        return;
    page_seen = calloc(cfg.ram_size >> 12, sizeof *page_seen);
    page_entered = calloc(BLOCKS_MAX, 1);
}

// The key of a page that is shared at this address, or 0.
static u32 shared_key_there(u64 frame, u64 page, bool moves) {
    if (moves)
        return header_image && page_homes()[frame >> 12] == (page | 1) ? KEY_PAGE | ANY_WAY << PAGE_WAY_SHIFT | (u32)(frame >> 12) : 0;
    for (u32 way = 0; page_seen && way < ANY_WAY; way++)
        if (page_seen[frame >> 12][way].page == (page | 1))
            return KEY_PAGE | way << PAGE_WAY_SHIFT | (u32)(frame >> 12);
    return 0;
}

// A block at the page's end is made from the next page too. If there is one, it stands for whoever has the same next page.
static int shared_end(u32 key, u64 rip) {
    if ((rip & 0xfff) <= PAGE_LAST_START)
        return (int)key;
    key |= KEY_PAGE_END;
    const u32 hit = map_find((int)key, rip);
    u64 next;
    if (hit && hblocks[hit - 1].frame[1] != ~0ULL && (!fetch_walk((rip | 0xfff) + 1, &next) || (next & ~0xfffULL) != hblocks[hit - 1].frame[1])) {
        alone_why[1]++;
        return 0;
    }
    return (int)key;
}

static int shared_page_key(int view, u64 cr3, int cpl, u64 rip) {
    if (!page_seen || !page_entered || cpl != 3 || tr_compat || rip >> 47) {
        alone_why[0]++;
        return 0;
    }
    u64 gpa, page = rip & ~0xfffULL, table = cr3 & 0x000FFFFFFFFFF000ULL;
    walk_cr3 = cr3;
    walk_cpl = cpl;
    fetch_cache_valid = 0;
    fetch_cache_next = 0;
    if (!fetch_walk(rip, &gpa) || gpa >= cfg.ram_size) {
        alone_why[2]++;
        return 0;
    }
    page_frame = gpa & ~0xfffULL;
    PageSeen *seen = page_seen[gpa >> 12], *room = NULL;
    bool elsewhere = false;
    for (u32 way = 0; way < ANY_WAY; way++) {
        if ((seen[way].page & ~1ULL) != page) {
            elsewhere |= seen[way].page != 0;
            if (!seen[way].page || (!(seen[way].page & 1) && !(room && !room->page)))
                room = &seen[way];
            continue;
        }
        if (!(seen[way].page & 1) && seen[way].table == table && !kept_wants(rip)) {
            alone_why[3]++;
            return 0;
        }
        seen[way].page |= 1;
        return shared_end(KEY_PAGE | way << PAGE_WAY_SHIFT | (u32)(gpa >> 12), rip);
    }
    if (elsewhere || (!kept_wants(rip) && any_expected(view, page))) {
        const u32 key = any_key(view, page_frame, page);
        const int end = key ? shared_end(key, rip - tr_moved) : 0;
        if (end)
            return end;
        if (key) {
            tr_image = 0;
            tr_moved = 0;
            return 0;
        }
    }
    if (!room) {
        alone_why[4]++;
        return 0;
    }
    *room = (PageSeen){page, table};
    if (!kept_wants(rip)) {
        alone_why[5]++;
        return 0;
    }
    room->page |= 1;
    return shared_end(KEY_PAGE | (u32)(room - seen) << PAGE_WAY_SHIFT | (u32)(gpa >> 12), rip);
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
    u32 mask = hash_entries(view) - 1;
    for (u32 h = crc32c64(rip) & mask; t[h * 2]; h = (h + 1) & mask)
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
        if (!hb->dead && hb->view == key && hb->rip != rip && page_entered[it - 1] && !shared_known(view, hb->rip + tr_moved)) {
            tr_hash_insert(view, hb->rip + tr_moved, tr_cc_va(cc_base + hb->entry_word));
            stats.pages_filled++;
        }
        it = next;
    }
}

// The view's mapping of the block's page has changed.
static void shared_unmap(u32 idx, int view) {
    if (stats.invalidation_membership_reliable && !shared_in_table(idx, view))
        return;
    hash_lock(view);
    hash_take_out(view, rip_here(&hblocks[idx], view));
    if (stats.invalidation_membership_reliable)
        __atomic_and_fetch(&shared_hash_views[idx][view / 64], ~(1ULL << (view % 64)), __ATOMIC_RELEASE);
    hash_unlock(view);
}

// A block of one address space goes while its page stays in its frame: the process has ended, or has let go of the page. Whoever comes next is a second one, also if its
// tables begin at the same place, as they do when programs run one after the other.
static void shared_left(const HostBlock *hb) {
    if (!page_seen || hb->cpl != 3 || hb->compat || hb->frame[0] == ~0ULL || hb->frame[0] >= cfg.ram_size)
        return;
    PageSeen *seen = page_seen[hb->frame[0] >> 12];
    for (u32 way = 0; way < ANY_WAY; way++)
        if (seen[way].page == (hb->rip & ~0xfffULL))
            seen[way].page |= 1;
}

static void shared_frame_gone(u64 gpa) {
    if (page_seen)
        memset(page_seen[gpa >> 12], 0, sizeof *page_seen);
    if (header_image) {
        __atomic_store_n(page_homes() + (gpa >> 12), 0, __ATOMIC_RELEASE);
        header_image[gpa >> 12] = 0;
    }
}

// ---- Entries made in the monitor ----
// A process that reaches a page others have run finds its blocks in the table of the shared domains, and the monitor puts them into the process's own table, with no way out
// of the VM (page_enter there). So a table has two writers, and a lock. The monitor only tries it, and asks here if it's taken.
static void hash_lock(int view) {
    u32 *lock = &view_hashes()->lock[view];
    for (u32 n = 1; __atomic_exchange_n(lock, 1, __ATOMIC_ACQUIRE); n++)
        if (n % 64)
            __asm__ volatile("yield");
        else
            sched_yield(); // its vCPU may have been put aside in between
}

static void hash_unlock(int view) { __atomic_store_n(&view_hashes()->lock[view], 0, __ATOMIC_RELEASE); }

static void shared_inside(void) {
    static int resume = -1;
    if (resume < 0) {
        const char *asked = getenv("UVM_VMM_ENGINE_RESUME");
        resume = !asked || strcmp(asked, "0");
    }
    view_hashes()->no_resume = !resume;
    u32 may = page_seen && stats.invalidation_membership_reliable && enter_inside && !cfg.profile_invalidations;
    if (view_hashes()->inside != may)
        __atomic_store_n(&view_hashes()->inside, may, __ATOMIC_RELEASE);
}

// ---- Lookup tables that grow ----
// An address space's table has 32,768 places and was emptied at three quarters. A compiler enters its code by more than that, so it lost all of them several
// times in each run, and each came back by a way out of the VM. A table that fills now moves into a larger one, lent until the address space ends.

static void hash_clear(int view) {
    memset(hash_table(view), 0, hash_entries(view) * 16);
    tags_clear(view);
}

static void hash_give_back(int view) {
    u32 *lent = hash_lent(view);
    if (*lent) {
        hash_big_lent &= ~(1ULL << (*lent - 1));
        memset(cfg.priv + OFF_HASH + (u64)view * HASH_BYTES, 0, HASH_FIRST_BYTES);
    }
    __atomic_store_n(lent, 0, __ATOMIC_RELEASE);
}

static bool hash_grow(int view) {
    if (*hash_lent(view) || !~hash_big_lent)
        return false;
    u32 n = (u32)__builtin_ctzll(~hash_big_lent), used = 0, mask = HASH_BIG_ENTRIES - 1;
    u64 *from = hash_table(view), *to = (u64 *)(cfg.priv + OFF_HASH_BIG + n * HASH_BIG_BYTES + HASH_FIRST_BYTES);
    memcpy((u8 *)to - HASH_FIRST_BYTES, hash_distances(view), HASH_FIRST_BYTES);
    for (u32 i = 0; i < HASH_ENTRIES; i++) {
        u64 rip = from[i * 2];
        if (rip <= 1)
            continue;
        u32 h = crc32c64(rip) & mask;
        while (to[h * 2])
            h = (h + 1) & mask;
        to[h * 2 + 1] = from[i * 2 + 1];
        to[h * 2] = rip;
        used++;
    }
    hash_big_lent |= 1ULL << n;
    __atomic_store_n(hash_lent(view), n + 1, __ATOMIC_RELEASE);
    // Another processor may still look here until its next miss, which sends it to the monitor and on to the new one. It must find nothing that a kill would miss.
    for (u32 i = 0; i < HASH_ENTRIES; i++)
        __atomic_store_n(&from[i * 2], 0, __ATOMIC_RELAXED);
    hash_slots_used[view] = used;
    return true;
}
_Static_assert(HASH_BIG_TABLES == 64 && HASH_BIG_LENT < 64, "one bit for each");
