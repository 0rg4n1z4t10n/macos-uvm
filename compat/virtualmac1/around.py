#!/usr/bin/env python3
"""around.py BUILD DRIVER|all TEXT...: which drivers have a text, or the few instructions of a driver around each use of a text, and the function's calls by name. Nothing else of the driver is shown."""
import struct, sys
from capstone import CS_ARCH_ARM64, CS_MODE_ARM, Cs
from kexts import arm64e, drivers
from look import volume

e, im, v = volume(sys.argv[1])
if sys.argv[2] == "all":
    for n, d in drivers(v).items():
        b = v.open(d["exe"]) if d["exe"] and "OSKernelResource" not in d["info"] else b""
        for t in sys.argv[3:]:
            if t.encode() in b:
                print(n, "has", t, [p.get("IONameMatch") for p in d["info"].get("IOKitPersonalities", {}).values()])
    sys.exit()
d = drivers(v)[sys.argv[2]]
b = arm64e(v.open(d["exe"]))
segs, syms, o = [], [], 32
for _ in range(struct.unpack_from("<I", b, 16)[0]):
    c, n = struct.unpack_from("<II", b, o)
    if c == 0x19:
        segs.append(struct.unpack_from("<QQQQ", b, o + 24) + (b[o + 8:o + 24].rstrip(b"\0").decode(),))
    elif c == 2:
        so, sn, st, sl = struct.unpack_from("<4I", b, o + 8)
        syms = sorted((struct.unpack_from("<Q", b, so + 16 * i + 8)[0], b[(p := st + struct.unpack_from("<I", b, so + 16 * i)[0]):b.index(b"\0", p)].decode()) for i in range(sn) if b[so + 16 * i + 4] & 0xE == 0xE)
    o += n
place = lambda off: next(a + off - f for a, s, f, fs, _ in segs if f <= off < f + fs)
text = next(s for s in segs if s[4] == "__TEXT_EXEC")
code = list(struct.unpack_from("<%dI" % (text[3] // 4), b, text[2]))
name = lambda a: next((n for x, n in reversed(syms) if x <= a), "?")
print("texts:", [t for t in {x.decode() for x in b.split(b"\0") if 5 < len(x) < 80 and x.isascii() and any(y.encode() in x for y in ("gic", "GIC", "phys", "redist"))}])
md = Cs(CS_ARCH_ARM64, CS_MODE_ARM)
for t in sys.argv[3:]:
    if t.startswith("="):  # =TEXT: names of functions with TEXT; ==NAME: one function
        for i, (a, n) in enumerate(syms):
            if t[1] != "=" and t[1:] in n and text[0] <= a < text[0] + text[3]:
                print(hex(a), n)
            if t[1:] == "=" + n:
                end = next(x for x, _ in syms[i + 1:] + [(a + 1200, "")] if x > a)
                for q in md.disasm(b[text[2] + a - text[0]:text[2] + min(end, a + 1600) - text[0]], a):
                    print(hex(q.address), q.mnemonic, q.op_str, "; " + name(int(q.op_str[1:], 16)) if q.mnemonic == "bl" else "")
        continue
    at = place(b.index(t.encode() + b"\0"))
    for i in range(len(code) - 1):
        w, x = code[i], code[i + 1]
        if w & 0x9F000000 == 0x90000000 and x & 0xFFC00000 == 0x91000000:
            pc = text[0] + 4 * i
            imm = (w >> 5 & 0x7FFFF) << 2 | w >> 29 & 3
            imm -= (imm >> 20) << 21
            if (pc & ~0xFFF) + (imm << 12) + (x >> 10 & 0xFFF) == at:
                print("##", t, "in", name(pc), hex(pc))
                for q in md.disasm(b[text[2] + 4 * max(0, i - 40):text[2] + 4 * (i + 70)], text[0] + 4 * max(0, i - 40)):
                    print(hex(q.address), q.mnemonic, q.op_str, "; " + name(int(q.op_str[1:], 16)) if q.mnemonic == "bl" else "")
