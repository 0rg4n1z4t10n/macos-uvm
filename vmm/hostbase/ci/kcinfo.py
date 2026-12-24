#!/usr/bin/env python3
"""What is in a kernel collection: kcinfo.py KC [WORD...]. Architecture, UUID, entry count, and the
bundles whose name contains one of the words."""
import mmap, struct, sys

with open(sys.argv[1], "rb") as f:
    m = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
    magic, cpu, sub, kind, count = struct.unpack_from("<5I", m)
    if magic != 0xFEEDFACF:
        sys.exit("not a Mach-O file: %s" % m[:16].hex())
    names, uuid, at = [], "", 32
    for _ in range(count):
        cmd, size = struct.unpack_from("<2I", m, at)
        if cmd == 0x80000035:
            text = at + struct.unpack_from("<I", m, at + 24)[0]
            names.append(m[text:m.find(b"\0", text)].decode())
        elif cmd == 0x1B:
            uuid = m[at + 8:at + 24].hex()
        at += size
print("cpu %#x type %d uuid %s, %d bundles" % (cpu, kind, uuid, len(names)))
print("  " + " ".join(n for n in names if any(w.lower() in n.lower() for w in sys.argv[2:])))
