#!/usr/bin/env python3
"""check_swap.py CODE: the instructions that turn a swap of 612 bytes into one of 628, run in an emulated processor: what the driver's own function gets, what comes back, and that a long or a wrong record goes through as it is."""
import os, sys
from unicorn import Uc, UC_ARCH_ARM64, UC_MODE_ARM, UC_HOOK_CODE
from unicorn.arm64_const import *

CODE, RECORD, STACK, BACK, ENTRY = 0x100000, 0x200000, 0x300000, 0x102000, 0x100100
code = open(sys.argv[1], "rb").read()


def one(size):
    u = Uc(UC_ARCH_ARM64, UC_MODE_ARM)
    for at in CODE, RECORD, STACK:
        u.mem_map(at, 0x10000)
    record = os.urandom(size)
    u.mem_write(CODE, code), u.mem_write(RECORD, record)
    top, got, steps = STACK + 0x8000, [], [0]
    for r, v in (UC_ARM64_REG_SP, top), (UC_ARM64_REG_X0, 0x77), (UC_ARM64_REG_X1, RECORD), (UC_ARM64_REG_W2, size), (UC_ARM64_REG_X30, BACK), (UC_ARM64_REG_X29, 0x1234), (UC_ARM64_REG_X19, 0x19):
        u.reg_write(r, v)

    def each(u, at, _, __):
        """The emulator has no signed addresses, so those two instructions are carried out here."""
        steps[0] += 1
        w = int.from_bytes(u.mem_read(at, 4), "little")
        if at == ENTRY + 4:
            n = u.reg_read(UC_ARM64_REG_W2)
            got.append((u.reg_read(UC_ARM64_REG_X0), n, bytes(u.mem_read(u.reg_read(UC_ARM64_REG_X1), n))))
        if at in (BACK, ENTRY + 28):
            got.append("back" if at == BACK else "refused")
            u.emu_stop()
        elif w == 0xD503237F:
            u.reg_write(UC_ARM64_REG_PC, at + 4)
        elif w == 0xD65F0FFF:
            u.reg_write(UC_ARM64_REG_PC, u.reg_read(UC_ARM64_REG_X30))

    u.hook_add(UC_HOOK_CODE, each)
    u.emu_start(ENTRY, 0, count=5000)
    after = [u.reg_read(r) for r in (UC_ARM64_REG_SP, UC_ARM64_REG_X29, UC_ARM64_REG_X19)]
    return record, got, after == [top, 0x1234, 0x19], steps[0]


r, got, kept, n = one(612)
assert got == [(0x77, 628, r[:0x40] + bytes(16) + r[0x40:]), "back"] and kept, got
r, got, kept, m = one(628)
assert got == [(0x77, 628, r), "back"] and kept, got
r, got, _, _ = one(600)
assert got == [(0x77, 600, r), "refused"], got
print("a short record: %d instructions, a long one: %d, a wrong one is refused as before" % (n, m))
