// SPDX-License-Identifier: Apache-2.0
//
// Straight ways from one page of code to another, a part of the engine's translate.c (kept.patch includes it there).
//
// Blocks of pages that programs share join only within their page, as another address space may have another page at the target. So each call and jump to the next page
// went through the table of its address space, by a hash, and on through a register: 9 % of a build. Now each address space has a tag for each page of code that it has
// entered, the page's key and address. A way out to a block of another page compares the target's tag, two loads, and goes straight on.
//
// A tag is there only while the address space's table has an entry of that page or had one, under the same lock, and it goes with the first thing that takes one of the
// page's entries away: a change of the mapping, a store to the frame, the end of the address space. Places are shared by pages 64 MB apart: the later one has it, and
// the other goes through the table as before.
//
// In a file of kept translations keys mean nothing, so these ways are taken back before it is written.
#define TAG_WAYS_MAX (2u << 20)

static struct { u32 at, was; } *tag_ways; // words that lead to such a way now, and what they were
static u32 tag_way_count;
static int tags_on = -1;

static u32 shared_key_there(u64 frame, u64 page, bool moves);

static u64 *tag_place(int view, u64 rip) { return (u64 *)(cfg.priv + OFF_PAGE_TAGS + (u64)view * PAGE_TAGS_BYTES) + engine_page_tag_at(rip); }

static void tag_note(int view, u64 rip, u64 arm) {
    HostBlock *hb = block_at((u32)(cc_host(arm) - cc_base));
    if (hb && KEY_IS_PAGE(hb->view) && !((u32)hb->view & KEY_PAGE_END) && rip_here(hb, view) == rip)
        __atomic_store_n(tag_place(view, hb->rip), engine_page_tag(hb->view, hb->rip), __ATOMIC_RELEASE);
}

static void tag_drop(int view, u64 rip) {
    if (rip >> 47)
        return;
    __atomic_store_n(tag_place(view, rip), 0, __ATOMIC_RELEASE);
    u64 moved;
    for (u32 i = 0; view_images && i < view_images[view].count; i++)
        if (any_distance(view, view_images[view].image[i], &moved) && rip - moved - images[view_images[view].image[i]].home < images[view_images[view].image[i]].span)
            __atomic_store_n(tag_place(view, rip - moved), 0, __ATOMIC_RELEASE);
}

static void tags_clear(int view) { memset(cfg.priv + OFF_PAGE_TAGS + (u64)view * PAGE_TAGS_BYTES, 0, PAGE_TAGS_BYTES); }

static void tag_way_note(const u32 *at, u32 was) {
    tag_ways[tag_way_count].at = (u32)(at - cc_base);
    tag_ways[tag_way_count++].was = was;
}

typedef struct { u64 rip; u32 key; } TagNeed; // which page's tag says that the block stands for an address space

// A block across a page's end needs both its pages, and who comes from the first one has that. A block that only begins there needs no more than its page.
static bool tag_needed(const HostBlock *from, const HostBlock *to, TagNeed *need) {
    *need = (TagNeed){to->rip, to->view};
    if (!((u32)to->view & KEY_PAGE_END))
        return true;
    if (!from || (u32)from->view != ((u32)to->view & ~KEY_PAGE_END) || (from->rip ^ to->rip) >> 12)
        return false;
    if (to->frame[1] == ~0ULL)
        need->key = 0;
    else {
        need->rip = (to->rip | 0xfff) + 1;
        need->key = shared_key_there(to->frame[1], need->rip, KEY_MOVES(to->view));
    }
    return to->frame[1] == ~0ULL || need->key;
}

static bool tag_way_fits(const HostBlock *from, const HostBlock *to, TagNeed *need) {
    if (tags_on < 0) {
        const char *how = getenv("UVM_VMM_ENGINE_TAGS");
        tags_on = !how || strcmp(how, "0");
    }
    if (tags_on && !tag_ways)
        tag_ways = mmap(NULL, TAG_WAYS_MAX * sizeof *tag_ways, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (!tags_on || !to || image_of(to->view, to->rip) != (from ? image_of(from->view, from->rip) : 0) || !KEY_IS_PAGE(to->view) || tag_way_count + 2 > TAG_WAYS_MAX || !tag_needed(from, to, need))
        return false;
    const i64 reach = cc_base + to->entry_word - tr_cc;
    return reach > -(1 << 25) + 16 && reach < (1 << 25);
}

// At the cursor: to the block if the tag is right, else on to SLOW. Keeps the flags and x30.
static void tag_way(const HostBlock *to, const TagNeed *need, const u32 *slow) {
    if (!need->key) {
        b_rel((int)(cc_base + to->entry_word - tr_cc));
        return;
    }
    ldst(1, 8, S1, (Addr){.base = CTX, .imm = __builtin_offsetof(EngineCtx, page_tags)});
    movimm(S0, engine_page_tag_at(need->rip));
    ldst(1, 8, S1, (Addr){.base = S1, .index = S0, .reg_form = true, .shift = true});
    movimm(S0, engine_page_tag(need->key, need->rip));
    logic_reg(1, 2, 0, S1, S1, S0);
    cbz(1, 1, S1, (int)(slow - tr_cc));
    b_rel((int)(cc_base + to->entry_word - tr_cc));
}

static void tag_ways_back(void) {
    for (u32 i = 0; i < tag_way_count; i++)
        if (tag_ways[i].at < CC_PART2_WORD)
            cc_base[tag_ways[i].at] = tag_ways[i].was;
    tag_way_count = 0;
}
