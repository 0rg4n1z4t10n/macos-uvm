// SPDX-License-Identifier: Apache-2.0
//
// A jump or call through a pointer mostly goes where it went before: each stub by which one library calls another, and most of the kernel's. All of them went through
// the table of blocks, some 40 instructions and a branch that the processor has to guess, 8 to 9 % of the time in a start of macOS. Now each such place in the kernel
// and in the shared libraries remembers the first target that it had, and goes there if the pointer still says so.
//
// Only between blocks of one domain, where links stay as well: whoever runs the one has the other at the same address. Such a link leads to the block's first word,
// so a block that dies there stops it like any other. The words of a place that knows no target yet all lead on to the search, so that a processor that sees some of
// the new ones and some of the old goes the long way and never a wrong one. The first who comes writes them; nobody writes them again.
//
// Part of the engine's translate.c, which writes the place, and of the monitor, which fills it in. x16 holds the pointer, x22 gets the block, x17 is free.
#define GUESS_WORDS 8 // before the word that asks

#ifdef GUESS_IN_MONITOR
static void guess_note(u32 *asks, u64 target, u64 arm) {
    const BlockEntry *from = find_block((u64)asks), *to = find_block(arm);
    const u64 at = (u64)asks - PRIV_VA - OFF_CC;
    if (!from || !(from->key & 0x40000000u) || at >= 2 * CC_SIZE) // KEY_DOMAIN
        return;
    const u64 search = PRIV_VA + (at < CC_SIZE ? OFF_STUBS : OFF_STUBS_0B); // vectors.s begins with it
    u32 was = 0xD4000001u | SVC_GUESS << 5;
    if (!__atomic_compare_exchange_n(asks, &was, 0x94000000u | ((u32)((i64)(search - (u64)asks) >> 2) & 0x3ffffff), false, __ATOMIC_ACQ_REL, __ATOMIC_RELAXED))
        return;
    u32 *w = asks - GUESS_WORDS;
    const bool high = target >> 63;
    const u64 bits = high ? ~target : target;
    if (!to || to->key != from->key || to->rip != target || arm != PRIV_VA + OFF_CC + (u64)to->arm_off * 4 || bits >> 48) {
        code_changed(asks);
        return;
    }
    const i64 pages = (i64)(arm >> 12) - (i64)((u64)(w + 5) >> 12);
    const u32 now[GUESS_WORDS] = {
        (high ? 0x92800000u : 0xD2800000u) | (u32)(bits & 0xffff) << 5 | 17, // movn or movz
        0xF2A00000u | (u32)(target >> 16 & 0xffff) << 5 | 17,
        0xF2C00000u | (u32)(target >> 32 & 0xffff) << 5 | 17,
        0xCA100231u, // eor x17, x17, x16
        0xB5000091u, // cbnz x17, the word that asks
        0x90000000u | ((u32)pages & 3) << 29 | ((u32)(pages >> 2) & 0x7ffff) << 5 | 22, // adrp x22
        0x91000000u | (u32)(arm & 0xfff) << 10 | 22 << 5 | 22,
        0x14000002u, // over the search
    };
    for (int i = GUESS_WORDS - 1; i >= 0; i--)
        __atomic_store_n(&w[i], now[i], __ATOMIC_RELEASE);
    __asm__ volatile("dc cvau, %0\n dc cvau, %1\n dsb ish\n ic ivau, %0\n ic ivau, %1\n dsb ish\n isb" : : "r"(w), "r"(asks) : "memory"); // 36 bytes, two lines at most
}
#else
static bool guess_on, guess_block;

static void guess_begin(int key, bool single) {
    static int on = -1;
    if (on < 0) {
        const char *how = getenv("UVM_VMM_ENGINE_GUESS");
        on = !how || strcmp(how, "0");
    }
    guess_on = on;
    guess_block = on && key & KEY_DOMAIN && !single && !tr_compat;
}

static int guess_words(void) { return guess_block ? GUESS_WORDS + 1 : 1; }

static void guess_search(void) {
    if (!guess_block) {
        to_stub(true, tr_stub_lookup);
        return;
    }
    for (int i = GUESS_WORDS; i; i--)
        b_rel(i);
    svc(SVC_GUESS);
}
#endif
