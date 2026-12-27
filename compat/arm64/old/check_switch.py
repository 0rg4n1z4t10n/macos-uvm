#!/usr/bin/env python3
"""check_switch.py KERNEL [KERNEL-FOR-VMS]: the instructions that answer for S3_4_c15_c2_7, run in an emulated processor for every register, both directions, other illegal instructions and other exceptions. KERNEL is check_switch.c's output. Needs unicorn."""
import struct, sys
from unicorn import Uc, UC_ARCH_ARM64, UC_MODE_ARM, UC_HOOK_CODE, UcError
from unicorn.arm64_const import *

BASE, USER, STACK = 0x100000, 0x200000, 0x300000
code = open(sys.argv[1], "rb").read()
ESR, ELR, KEPT, PAR = (3, 0, 5, 2, 0), (3, 0, 4, 0, 1), (3, 3, 13, 0, 7), (3, 0, 7, 4, 0)
X = [globals()[f"UC_ARM64_REG_X{i}"] for i in range(31)]


THREAD = (3, 0, 13, 0, 4)
memory = {}


def one(instruction, esr, kept=0x1122334455667788, readable=True, thread=None, code=code):
    """The emulator has no such exceptions, so the system's instructions are carried out here and all others by it."""
    u = Uc(UC_ARCH_ARM64, UC_MODE_ARM)
    for at in BASE, USER, STACK:
        u.mem_map(at, 0x10000)
    u.mem_write(BASE, code)
    if thread and memory:
        u.mem_write(BASE + 0x4000, memory[0])
    u.mem_write(USER, struct.pack("<I", instruction))
    regs = {i: 0xA000 + i for i in range(31)}
    for i, v in regs.items():
        u.reg_write(X[i], v)
    u.reg_write(UC_ARM64_REG_SP, STACK + 0x8000)
    s = {ESR: esr, ELR: USER, KEPT: kept, PAR: 0 if readable else 1, THREAD: thread}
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
    if thread:
        memory[0] = bytes(u.mem_read(BASE + 0x4000, 0x4000))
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

if len(sys.argv) > 2:
    vm = open(sys.argv[2], "rb").read()
    A, B = 0xFFFFFFE0001A4400, 0xFFFFFFE0001A4A00
    for t in range(32):
        for thread, w, want in (A, 0xD51CF2E0 | t, {}), (B, 0xD53CF2E0 | t, {t: 0}), (A, 0xD53CF2E0 | t, {}), (B, 0xD51CF2E0 | (t + 1) % 32, {}), (A, 0xD53CF2E0 | t, {}):
            how, changed, s, n = one(w, 0x02000000, kept=0xDEAD, thread=thread, code=vm)
            assert (how, changed, s[ELR]) == ("back", want if t < 31 else {}, USER + 4), ("vm", t, hex(w), how, changed)
        memory.clear()
    for w, esr, readable in (0, 0x02000000, True), (0xD51CF2C0, 0x02000000, True), (0xD51CF2E0, 0x56000080, True), (0xD51CF2E0, 0x02000000, False):
        how, changed, s, _ = one(w, esr, readable=readable, thread=A, code=vm)
        assert (how, changed, s[KEPT], s[ELR]) == ("apple", {}, 0x1122334455667788, USER), ("vm", hex(w), hex(esr), how, changed)
    u = Uc(UC_ARCH_ARM64, UC_MODE_ARM)
    u.mem_map(BASE, 0x10000), u.mem_map(USER, 0x10000)
    u.mem_write(BASE, vm)
    u.reg_write(UC_ARM64_REG_X8, USER), u.reg_write(UC_ARM64_REG_X20, USER), u.reg_write(UC_ARM64_REG_X30, 0)
    u.emu_start(BASE + 0x1100, BASE + 0x1114)
    page = bytes(u.mem_read(USER, 0x1000))
    assert page[0x10C] == 1 and struct.unpack_from("<2Q", page, 0x110) == (0x3232777711107776, 0x3232777712107776) and page.count(0) == 0x1000 - 17, "the shared page"
    print("a kernel for VMs keeps the number of each thread, in at most", n, "instructions, and tells programs of the switch")
