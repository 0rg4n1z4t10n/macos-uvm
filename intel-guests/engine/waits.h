// SPDX-License-Identifier: Apache-2.0
//
// Ways out of blocks joined before anybody takes them, a part of the engine's translate.c (kept.patch includes it there).
//
// A way out was joined to its target when it was first taken: a trap into the monitor, for another page also one out of the VM, 1 to 2 us each. In the first second of a
// build they were a fifth of the time, though nearly all of the blocks came from an earlier start, where they had run one after the other. Now each way out waits in a list by
// its target. When the block that it leads to is there, in the same domain or in a page that this address space has entered, they are joined at once. A way to another page
// still compares that page's tag each time (tags.h), so a wrong guess costs a lookup and nothing else.
//
// This is the list, joins.h does the joining. UVM_VMM_ENGINE_JOINS=0 does without.
#define JOINS (8u << 20)
#define JOIN_HEADS (1u << 20)
#define JOIN_DUE 1024
#define JOIN_LOOKS 48

static u32 *join_heads, *join_next, *join_traps; // a trap's word in the cache; by the target's address, newest first
static u32 join_count, join_seen, join_due[JOIN_DUE], join_dues;
static int joins_on = -1;
static u64 joined_straight, joined_pages;

static inline u32 join_slot(u64 rip) { return (u32)(rip * 0x9E3779B97F4A7C15ULL >> 44) & (JOIN_HEADS - 1); }

static void joins_forget(void) {
    if (join_heads && join_count)
        memset(join_heads, 0, JOIN_HEADS * sizeof *join_heads);
    join_count = join_seen = join_dues = 0;
}

static void join_wait(const u32 *trap, u64 target) {
    if (joins_on < 0) {
        const char *how = getenv("UVM_VMM_ENGINE_JOINS");
        joins_on = !how || strcmp(how, "0");
        if (joins_on) {
            join_heads = mmap(NULL, JOIN_HEADS * sizeof *join_heads, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
            join_next = mmap(NULL, JOINS * sizeof *join_next, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
            join_traps = mmap(NULL, JOINS * sizeof *join_traps, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        }
    }
    if (!joins_on || join_count == JOINS || cur_part) // one address space's own blocks are too many and live too short
        return;
    u32 *head = &join_heads[join_slot(target)];
    join_traps[join_count] = (u32)(trap - cc_base);
    join_next[join_count] = *head;
    *head = ++join_count;
}

static void join_block(const HostBlock *hb) {
    if (joins_on > 0 && join_dues < JOIN_DUE && !KEY_PART(hb->view))
        join_due[join_dues++] = (u32)(hb - hblocks);
}
