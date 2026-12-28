#!/usr/bin/env python3
"""check_switch.py KERNEL: the instructions that answer for S3_4_c15_c2_7, run in an emulated processor for every register, both directions, other illegal instructions and other exceptions. KERNEL is check_switch.c's output. Needs unicorn."""
import struct, sys
from unicorn import Uc, UC_ARCH_ARM64, UC_MODE_ARM, UC_HOOK_CODE, UcError
from unicorn.arm64_const import *

BASE, USER, STACK = 0x100000, 0x200000, 0x300000
code = open(sys.argv[1], "rb").read()
ESR, ELR, KEPT, PAR = (3, 0, 5, 2, 0), (3, 0, 4, 0, 1), (3, 3, 13, 0, 7), (3, 0, 7, 4, 0)
X = [globals()[f"UC_ARM64_REG_X{i}"] for i in range(31)]


def one(instruction, esr, kept=0x1122334455667788, readable=True):
    """The emulator has no such exceptions, so the system's instructions are carried out here and all others by it."""
    u = Uc(UC_ARCH_ARM64, UC_MODE_ARM)
    for at in BASE, USER, STACK:
        u.mem_map(at, 0x10000)
    u.mem_write(BASE, code)
    u.mem_write(USER, struct.pack("<I", instruction))
    regs = {i: 0xA000 + i for i in range(31)}
    for i, v in regs.items():
        u.reg_write(X[i], v)
    u.reg_write(UC_ARM64_REG_SP, STACK + 0x8000)
    s = {ESR: esr, ELR: USER, KEPT: kept, PAR: 0 if readable else 1}
    ended, steps = [], [0]

    def each(u, at, size, _):
        w, = struct.unpack("<I", u.mem_read(at, 4))
        steps[0] += 1
        if w == 0xD69F03E0 or at == BASE + 0x1000:
            ended.append("back" if w == 0xD69F03E0 else "apple")
            u.emu_stop()
            return
        if w >> 22 == 0xD5000000 >> 22 and w >> 20 & 1:
            r, t = (w >> 19 & 1 | 2, w >> 16 & 7, w >> 12 & 15, w >> 8 & 15, w >> 5 & 7), w & 31
            if w >> 21 & 1:
                u.reg_write(X[t], s[r])
            else:
                s[r] = u.reg_read(X[t]) if t < 31 else 0
        elif w not in (0xD5087840, 0xD5033FDF):
            return
        u.reg_write(UC_ARM64_REG_PC, at + 4)

    u.hook_add(UC_HOOK_CODE, each)
    at = BASE + 0x800 + 0x400
    for _ in range(100):
        try:
            u.emu_start(at, 0, count=1)
        except UcError as e:
            return "error %s at %#x" % (e, u.reg_read(UC_ARM64_REG_PC) - BASE), None, None, None
        at = u.reg_read(UC_ARM64_REG_PC)
        if ended:
            break
    now = {i: u.reg_read(X[i]) for i in range(31)}
    assert u.reg_read(UC_ARM64_REG_SP) == STACK + 0x8000, "stack"
    return ended[0] if ended else "lost", {i: v for i, v in now.items() if v != regs[i]}, s, steps[0]


for t in range(64):
    t, esr = t % 32, 0x02000000 if t < 32 else 0x62000000
    how, changed, s, n = one(0xD51CF2E0 | t, esr)
    assert (how, changed, s[KEPT], s[ELR]) == ("back", {}, 0xA000 + t if t < 31 else 0, USER + 4), ("write", t, how, changed, s)
    how, changed, s, m = one(0xD53CF2E0 | t, esr)
    assert (how, changed, s[KEPT], s[ELR]) == ("back", {t: 0x1122334455667788} if t < 31 else {}, 0x1122334455667788, USER + 4), ("read", t, how, changed, s)
for w, esr, readable in (0, 0x02000000, True), (0xD51CF2C0, 0x02000000, True), (0xD53EF1A0, 0x02000000, True), (0xD53EF1A0, 0x62000000, True), (0xD51CF2E0, 0x56000080, True), (0xD51CF2E0, 0x92000004, True), (0xD51CF2E0, 0x02000000, False):
    how, changed, s, _ = one(w, esr, readable=readable)
    assert (how, changed, s[KEPT], s[ELR]) == ("apple", {}, 0x1122334455667788, USER), (hex(w), hex(esr), how, changed, s)
print("the switch is answered for all 32 registers, in at most", max(n, m), "instructions")
