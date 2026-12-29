// SPDX-License-Identifier: Apache-2.0
//
// The ways out of blocks, away from the blocks, a part of the engine's translate.c (kept.patch includes it there).
//
// A way out that nobody has taken yet ends in a trap with the address where it leads. In a build those traps were one word in six of the code cache, between code that
// runs, and a processor reads its instructions by lines and pages: a third of the samples in rarely run code stood at a block's first instruction, waiting for it. The cache
// is dealt out in pieces of WAYS_PIECE, blocks from a piece's lower end up and their traps from its upper end down, in reach of a conditional branch.
//
// A trap here is SVC_CALL or else always SVC_JCC: the trap, where it leads (two words) and how many words before it the branch is that comes here. That branch is what gets linked, and the
// trap too, for a branch that doesn't reach. A trap that follows a block's last instruction because the monitor reads it there stays in the block.
#define WAYS_PIECE ((1u << 20) / 4)
#define WAYS_BLOCK (16u << 10) // words, more than any block has

static u32 *way_end[2], *way_at[2]; // of the piece in use: its end, and the lowest trap
static u32 *way_visible; // from here up to where a batch began, traps are still to be made visible to the processors
static bool model_batch; // whoever asks for many blocks makes them visible to the processors at once
static u32 *model_batch_from;

static void ways_forget(int part) { way_end[part] = way_at[part] = cc_cursor[part]; }

static inline bool ways_room(int part) { return way_at[part] - cc_cursor[part] >= (i64)WAYS_BLOCK; }

static u32 *ways_next(int part) {
    u32 *next = way_end[part];
    for (int bank = part ? 2 : 0; bank < (part ? 3 : 2); bank++) {
        u32 *stubs = cc_base + (bank_stubs_off(bank) - OFF_CC) / 4;
        if (next >= stubs && next < stubs + STUBS_BYTES / 4)
            next = stubs + STUBS_BYTES / 4;
    }
    return next;
}

static bool ways_full(int part) { return !ways_room(part) && ways_next(part) + WAYS_PIECE > cc_base + part * CC_PART2_WORD + cc_limit[part] / 4; }

static void ways_batch_shown(void) {
    if (model_batch_from) {
        sys_icache_invalidate(model_batch_from, (size_t)((u8 *)cc_cursor[cur_part] - (u8 *)model_batch_from));
        if (way_visible > way_at[cur_part])
            sys_icache_invalidate(way_at[cur_part], (size_t)((u8 *)way_visible - (u8 *)way_at[cur_part]));
        code_published();
    }
    model_batch_from = way_visible = NULL;
}

// Before a block or a tail is written at the cursor.
static void ways_ready(int part) {
    if (ways_room(part))
        return;
    ways_batch_shown();
    cc_cursor[part] = ways_next(part);
    static int gap = -1; // for tests: UVM_VMM_ENGINE_GAP_MB leaves so much room after the first pieces, so that ways reach far
    if (gap < 0)
        gap = getenv("UVM_VMM_ENGINE_GAP_MB") ? atoi(getenv("UVM_VMM_ENGINE_GAP_MB")) : 0;
    if (gap && !part && cc_cursor[0] >= cc_base + 2 * WAYS_PIECE) {
        way_end[0] = cc_cursor[0] + (u64)gap * WAYS_PIECE;
        cc_cursor[0] = ways_next(0);
        gap = 0;
    }
    way_end[part] = way_at[part] = cc_cursor[part] + WAYS_PIECE;
    ensure_code_cleared(part, way_end[part]);
}

#include "waits.h"

static u32 *way_out(u32 *site, u64 target, int kind) {
    u32 *trap = way_at[cur_part] -= 4;
    trap[0] = 0xD4000001u | (u32)(kind == SVC_CALL ? SVC_CALL : SVC_JCC) << 5;
    trap[1] = (u32)any_mark(target);
    trap[2] = (u32)(any_mark(target) >> 32);
    trap[3] = (u32)(trap - site);
    join_wait(trap, target);
    return trap;
}

static void ways_shown(u32 *from) {
    if (from == way_at[cur_part])
        return;
    if (model_batch) {
        if (!way_visible)
            way_visible = from;
        return;
    }
    sys_icache_invalidate(way_at[cur_part], (size_t)((u8 *)from - (u8 *)way_at[cur_part]));
}
