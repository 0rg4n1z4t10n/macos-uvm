#!/usr/bin/env python3
"""aprr11.py KERNEL...: where a kernel for the A12Z fills in the page that programs read, near 0x10c to 0x118 (WebKit's public source names these: whether a thread may switch its own memory between writable and
runnable, and the register's two values). Places, register numbers and offsets only."""
import re, struct, sys
from capstone import CS_ARCH_ARM64, CS_MODE_ARM, Cs
from same import segments, entries
md = Cs(CS_ARCH_ARM64, CS_MODE_ARM)
for path in sys.argv[1:]:
    b = open(path, "rb").read()
    at = next(a for w, a in entries(b) if w == "com.apple.kernel")
    va, _, fo, fs, _ = segments(b, at)["__TEXT_EXEC"]
    w = struct.unpack_from("<%dI" % (fs // 4), b, fo)
    print("==", path, hex(va), fs)
    byte = [i for i, x in enumerate(w) if x & 0xFFFFFC00 == 0x39000000 | 0x10C << 10]
    pair = [i for i, x in enumerate(w) if x & 0xFFC00000 == 0xF9000000 and (x >> 10 & 0xFFF) * 8 in (0x110, 0x118)]
    wide = [i for i, x in enumerate(w) if x & 0xFFC00000 == 0xA9000000 and x >> 15 & 0x7F == 0x110 // 8]
    print("bytes at 0x10c", len(byte), "words at 0x110, 0x118", len(pair), "pairs", len(wide))
    for i in byte:
        near = [j for j in pair + wide if abs(j - i) < 40]
        if near:
            print("place %#x" % (va + 4 * i))
            for x in md.disasm(struct.pack("<60I", *w[i - 30:i + 30]), va + 4 * (i - 30)):
                if re.match("st|mov|adr|ldr|cs|b|cb|tb|mrs|orr|add", x.mnemonic):
                    print("   ", hex(x.address - va - 4 * i), x.mnemonic, x.op_str)
    # A register set to the number 0x10c first
    odd = [i for i, x in enumerate(w) if x & 0xFFFFFFE0 == 0x52800000 | (0xC10C << 5) or x & 0xFFFFFFE0 == 0xF2800000 | (0xC10C << 5) or x & 0xFFFFFFE0 == 0xD2800000 | (0xC10C << 5)]
    print("numbers ending in c10c", [hex(va + 4 * i) for i in odd[:10]])
