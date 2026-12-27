#!/usr/bin/env python3
"""near11.py BUILD BUNDLE EXECUTABLE:OFFSET...: which function of a driver holds an offset into its code segment, and what that function calls before and after it. Names and field offsets only, no code. Runs in the folder compat/virtualmac1."""
import bisect, struct, sys
from capstone import CS_ARCH_ARM64, CS_MODE_ARM, Cs
from kexts import arm64e
from look import volume

_, im, v = volume(sys.argv[1])
md = Cs(CS_ARCH_ARM64, CS_MODE_ARM)
for one in sys.argv[2:]:
    path, _, offs = one.partition(":")
    b = arm64e(v.open("/System/Library/Extensions/" + path))
    p, names, text, stubs = 32, {}, None, {}
    for _ in range(struct.unpack_from("<I", b, 16)[0]):
        c, s = struct.unpack_from("<2I", b, p)
        if c == 0x19:
            name = b[p + 8:p + 24].rstrip(b"\0").decode()
            va, _, at, size = struct.unpack_from("<4Q", b, p + 24)
            if name == "__TEXT_EXEC":
                text = (va, at, size)
        if c == 2:
            at, n, st, _ = struct.unpack_from("<4I", b, p + 8)
            for i in range(n):
                x, kind, _, _, value = struct.unpack_from("<IBBHQ", b, at + 16 * i)
                if kind & 0x0E == 0x0E and not kind & 0xE0 and value:
                    names[value] = b[st + x:b.index(b"\0", st + x)].decode()
        p += s
    places = sorted(names)
    print(path, len(places), "names, code of", hex(text[2]))
    for o in offs.split(","):
        a = text[0] + int(o, 16)
        i = bisect.bisect_right(places, a) - 1
        start = places[i]
        end = places[i + 1] if i + 1 < len(places) else a + 64
        print(f" {o} = {names[start]} +{a - start:#x} of {end - start:#x}")
        for q in range(max(start, a - 0x180), min(end, a + 0x40), 4):
            for x in md.disasm(b[text[1] + q - text[0]:][:4], q):
                if x.mnemonic == "bl":
                    t = int(x.op_str[1:], 16)
                    print(f"   +{q - start:#x} calls {names.get(t, hex(t))}")
                elif x.mnemonic.startswith(("blr", "aut", "xpac")) or (abs(q - a) < 0x40 and "[" in x.op_str and "sp" not in x.op_str):
                    print(f"   +{q - start:#x} {x.mnemonic} {x.op_str}")
