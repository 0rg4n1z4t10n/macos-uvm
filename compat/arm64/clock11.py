#!/usr/bin/env python3
"""clock11.py BUILD KERNEL TEXT: where a kernel uses a text, and the constants within 40 instructions of it. Numbers only."""
import struct, sys
from capstone import CS_ARCH_ARM64, CS_MODE_ARM, Cs
from look import volume

_, im, v = volume(sys.argv[1])
b = v.open("/System/Library/Kernels/" + sys.argv[2])
md = Cs(CS_ARCH_ARM64, CS_MODE_ARM)
segments, p = [], 32
for _ in range(struct.unpack_from("<I", b, 16)[0]):
    c, s = struct.unpack_from("<2I", b, p)
    if c == 0x19:
        va, _, at, size, prot = struct.unpack_from("<4QI", b, p + 24)
        segments.append((va, at, size, prot, b[p + 8:p + 24].rstrip(b"\0").decode()))
    p += s
want, at = [], -1
while (at := b.find(b"\0" + sys.argv[3].encode() + b"\0", at + 1)) >= 0:
    want += [va + at + 1 - off for va, off, size, _, _ in segments if off <= at < off + size]
print("text at", [hex(x) for x in want])
for va, off, size, prot, name in segments:
    if not prot & 4:
        continue
    words = struct.unpack_from(f"<{size // 4}I", b, off)
    for i, a in enumerate(words[:-1]):
        for k in range(1, 6):
            if a & 0x9F000000 == 0x90000000 and i + k < len(words):
                n = words[i + k]
                if n & 0xFFC00000 == 0x91000000 and n >> 5 & 31 == a & 31:
                    imm = (a >> 5 & 0x7FFFF) << 2 | a >> 29 & 3
                    imm -= (imm >> 20) << 21
                    if ((va + 4 * i) & ~0xFFF) + (imm << 12) + (n >> 10 & 0xFFF) in want:
                        near = []
                        for q in range(max(0, i - 40), i + 40):
                            x = next(md.disasm(struct.pack("<I", words[q]), 0), None)
                            if x and x.mnemonic in ("mov", "movz", "orr") and "#" in x.op_str:
                                near.append((q - i, x.op_str.split("#")[-1]))
                        print(name, hex(va + 4 * i), "pair apart by", k, "constants", near)
                    break
        if a & 0x9F000000 == 0x10000000:
            imm = (a >> 5 & 0x7FFFF) << 2 | a >> 29 & 3
            imm -= (imm >> 20) << 21
            if va + 4 * i + imm in want:
                print(name, hex(va + 4 * i), "adr")
