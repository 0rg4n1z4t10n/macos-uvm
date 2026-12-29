// SPDX-License-Identifier: Apache-2.0
//
// Joins the ways out that wait in waits.h's lists, a part of the engine's translate.c (kept.patch includes it there).

static HostBlock *join_target(u32 key, u64 rip) {
    const u32 it = map_find((int)key, rip);
    return it && !hblocks[it - 1].dead && hblocks[it - 1].view == key ? &hblocks[it - 1] : NULL;
}

// Where a branch leads.
static u32 *join_leads(u32 *branch) {
    const u32 w = *branch;
    if ((w & 0x7C000000u) == 0x14000000u)
        return branch + ((i32)(w << 6) >> 6);
    if ((w & 0xFF000010u) == 0x54000000u || (w & 0x7E000000u) == 0x34000000u)
        return branch + ((i32)(w << 8) >> 13);
    return NULL;
}

static void join_try(int view, u32 asked, u32 which, const HostBlock *due) {
    u32 *trap = cc_base + join_traps[which];
    const u32 what = *trap;
    if (what != (0xD4000001u | SVC_JCC << 5) && what != (0xD4000001u | SVC_CALL << 5))
        return;
    const u64 target = any_plain(trap[1] | (u64)trap[2] << 32);
    if (due && due->rip != target)
        return;
    u32 *branch = trap - trap[3];
    if (join_leads(branch) != trap)
        return;
    const HostBlock *from = block_at((u32)(branch - cc_base));
    if (!from || from->dead)
        return;
    const u32 key = from->view, form = *branch;
    const HostBlock *to = due && due->view == key ? due : due ? NULL : join_target(key, target);
    if (to) {
        const bool plain = (form & 0x7C000000u) == 0x14000000u;
        const i64 off = cc_base + to->entry_word - branch, reach = plain ? 1 << 25 : 1 << 18;
        if (off < -reach || off >= reach)
            return;
        *branch = models_order && off == 1 && (form & 0xFC000000u) == 0x14000000u ? WORD_NOP : plain ? (form & 0xFC000000u) | ((u32)off & 0x3ffffff) : (form & ~(0x7ffffu << 5)) | ((u32)off & 0x7ffff) << 5;
        sys_icache_invalidate(branch, 4);
        joined_straight++;
        return;
    }
    if (!KEY_IS_PAGE(key) || key & KEY_PAGE_END || (target ^ from->rip) >> 12 == 0 || target >> 47 || (key != asked && *tag_place(view, from->rip) != engine_page_tag(key, from->rip)))
        return;
    if (due)
        to = KEY_IS_PAGE(due->view) && image_of(due->view, due->rip) == image_of(key, from->rip) && !((u32)due->view & KEY_PAGE_END) ? due : NULL;
    else {
        const u64 tag = __atomic_load_n(tag_place(view, target), __ATOMIC_ACQUIRE);
        to = tag && image_of((u32)tag, target) == image_of(key, from->rip) && tag == engine_page_tag((u32)tag, target) ? join_target((u32)tag, target) : NULL;
    }
    if (to) {
        joined_pages++;
        tr_lookup_tail(tr_cc_va(what == (0xD4000001u | SVC_CALL << 5) ? branch : trap), tr_cc_va(cc_base + to->entry_word));
    }
}

// The blocks made for this request can be entered now, so ways may lead to them.
static void joins_make(int view, u32 asked) {
    if (!join_dues && join_seen == join_count)
        return;
    HostBlock *last = last_tr_block;
    const u32 before = join_seen, dues = join_dues;
    join_dues = 0;
    for (u32 i = before; i < join_count && !tr_needs_flush(); i++)
        join_try(view, asked, i, NULL);
    join_seen = join_count;
    for (u32 d = 0; d < dues && !tr_needs_flush(); d++) {
        const HostBlock *hb = &hblocks[join_due[d]];
        if (hb->dead)
            continue;
        u32 looks = 0;
        for (u32 it = join_heads[join_slot(hb->rip)]; it && looks < JOIN_LOOKS; it = join_next[it - 1])
            if (it <= before) {
                looks++;
                join_try(view, asked, it - 1, hb);
            }
    }
    last_tr_block = last;
}
