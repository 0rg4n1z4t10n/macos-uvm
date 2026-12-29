// SPDX-License-Identifier: Apache-2.0
//
// Stores to the guest's page tables that change nothing for the shadow tables, a part of the monitor (monitor.c includes it before handle_data_abort).
//
// Each store to a page table stops the program, and the monitor's one lock was taken for it. In a start of macOS eight processors waited for that lock 7 % of the time.
// But most of these stores mean nothing to a processor: for each page that it maps, macOS sets a bit in the entry that x86 leaves to the system, as a lock of its own,
// and takes it away again (pmap_enter_options). Others put a note into an entry that is empty and stays so, or fill an empty one, of which no shadow holds anything.
// There is nothing to drop then, so nothing to lock: the entry is changed by one compare and swap, which fails if another processor touched it.
#define X_SOFT 0x07F0000000000E00ULL // bits 9 to 11 and 52 to 58: the system's own

static bool pt_quiet_change(u64 old, u64 next) {
    if (!((old ^ next) & ~X_SOFT))
        return true;
    return !(old & X_P) && (!(next & X_P) || (!(next & 0x000FFF0000000000ULL) && (next & X_ADDR) >= 0x1000 && (next & X_ADDR) < c->ram_size));
}

static bool pt_quiet(const Walk *w) {
    const u32 frame = (u32)(w->gpa >> 12), word = *(u32 *)c->elr;
    const u8 pi = __atomic_load_n(&page_info[frame], __ATOMIC_ACQUIRE);
    if (!c->hybrid || !(pi & PI_RAM) || !(pi & PI_PT) || (pi & (PI_CODE | PI_DIRECT)) || me->retain_n || in_rep_stub(c->elr) || !__atomic_load_n(&mirror_head[frame], __ATOMIC_RELAXED))
        return false;
    ArmAccess a;
    const bool plain = arm_decode(word, &a) && !a.load, swaps = (word & 0xBFE0FC00u) == 0x88E0FC00u, takes = (word & 0xBFE0FC00u) == 0xB8E08000u, counts = (word & 0xBF20CC00u) == 0xB8200000u;
    if (!plain && !swaps && !takes && !counts)
        return false;
    const u32 bytes = plain ? a.bytes : word >> 30 & 1 ? 8 : 4, rs = word >> 16 & 31, rt = word & 31, shift = (u32)(w->gpa & 7) * 8;
    if (bytes < 4 || w->gpa & (bytes - 1))
        return false;
    const u64 mask = bytes == 8 ? ~0ULL : 0xFFFFFFFFULL, with = (rs == 31 ? 0 : c->x[rs]) & mask, value = (rt == 31 ? 0 : c->x[rt]) & mask;
    u64 *slot = (u64 *)RAM(w->gpa & ~7ULL), whole = __atomic_load_n(slot, __ATOMIC_RELAXED), old;
    do {
        old = whole >> shift & mask;
        const u32 op = word >> 12 & 3;
        const u64 part = plain ? value : swaps ? (old == with ? value : old) : takes ? with : (op == 0 ? old + with : op == 1 ? old & ~with : op == 2 ? old ^ with : old | with) & mask;
        const u64 next = (whole & ~(mask << shift)) | part << shift;
        if (!pt_quiet_change(whole, next))
            return false;
        if (__atomic_compare_exchange_n(slot, &whole, next, false, __ATOMIC_SEQ_CST, __ATOMIC_RELAXED))
            break;
    } while (true);
    if (__atomic_load_n(&page_info[frame], __ATOMIC_SEQ_CST) & PI_CODE) { // code was found in the page meanwhile
        mon_lock();
        note_apply(frame);
        mon_unlock();
    }
    c->stat_pt_writes++;
    ((ViewHashes *)(PRIV_VA + OFF_HASH_LENT))->filled++;
    if (plain)
        arm_finish(&a, 0);
    else {
        if (swaps && rs != 31)
            c->x[rs] = old;
        else if (!swaps && rt != 31)
            c->x[rt] = old;
        c->elr += 4;
    }
    return true;
}
