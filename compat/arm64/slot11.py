#!/usr/bin/env python3
"""slot11.py BUILD LIBRARY CLASS FUNCTION...: which of a class's virtual functions the functions of a system library call, taking CLASS (as it stands in the name of its table) for what they call them on. Names and field offsets only.
FUNCTION is a part of its name; =N lists slot N."""
import re, struct, sys
from capstone import CS_ARCH_ARM64, CS_MODE_ARM, Cs
from look import volume
lib11 = {"__name__": "lib11"}
exec(open("lib11.py").read().split("\n_, im, v = volume")[0], lib11)
_, _, v = volume(sys.argv[1])
c = lib11["Held"](v, "/System/Library/dyld/dyld_shared_cache_arm64e")
l = lib11["Library"](c, sys.argv[2])
table = next(a for a, n in l.names.items() if n == "__ZTV" + sys.argv[3]) + 16
md = Cs(CS_ARCH_ARM64, CS_MODE_ARM)


def slot(n):
    p, = struct.unpack("<Q", c.read(l.place(table + n), 8))
    return l.names.get((p & 0x7FFFFFFF) + 0x180000000) or l.names.get(p & 0x7FFFFFFFFFF) or hex(p)


base, code = l.section("__TEXT,__text")
starts = [x for x in l.starts if base <= x < base + len(code)]
for want in sys.argv[4:]:
    if want[0] == "=":
        n = int(want[1:], 16)
        print("slot %#x" % n, slot(n))
        continue
    for i, a in enumerate(starts):
        if want not in l.names[a]:
            continue
        end = starts[i + 1] if i + 1 < len(starts) else a + 64
        print(l.names[a], end - a)
        tables, asked = {}, {}
        for x in md.disasm(code[a - base:end - base], a):
            r = [y.strip("[]!") for y in x.op_str.split(", ")]
            if x.mnemonic[:3] == "ldr" and len(r) in (2, 3) and x.mnemonic in ("ldr", "ldraa", "ldrb", "ldrh"):
                off = int(r[2][1:], 16) if len(r) == 3 and r[2][0] == "#" else 0
                if r[1] in tables or r[1] in ("x16", "x17"):
                    asked[r[0]] = off
                    if "!" in x.op_str:
                        asked[r[1]] = off
                else:
                    print("  +%#x reads %s at %#x" % (x.address - a, x.mnemonic, off))
            elif x.mnemonic[:3] in ("blr", "bra"):
                n = asked.get(r[0])
                print("  +%#x calls %s" % (x.address - a, "slot %#x %s" % (n, slot(n)) if n is not None else "a pointer"))
            elif x.mnemonic[:2] == "bl":
                print("  +%#x calls %s" % (x.address - a, l.names.get(int(x.op_str[1:], 16), "outside")))
            elif x.mnemonic in ("tbz", "tbnz", "cbz", "cbnz") or x.mnemonic[:2] == "b.":
                print("  +%#x %s %s" % (x.address - a, x.mnemonic, re.sub(r"#0x[0-9a-f]{6,}", lambda m: "+%#x" % (int(m[0][1:], 16) - a), ", ".join(r))))
