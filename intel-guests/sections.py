#!/usr/bin/env python3
"""sections.py FILE: a sum of each section of a program for the Mac, to compare two builds without their signatures."""
import hashlib, struct, sys

d = open(sys.argv[1], "rb").read()
at = 32
for _ in range(struct.unpack_from("<I", d, 16)[0]):
    kind, size = struct.unpack_from("<II", d, at)
    for s in range(at + 72, at + size - 79, 80) if kind == 0x19 else ():
        name = b",".join(n.strip(b"\0") for n in (d[s + 16:s + 32], d[s:s + 16])).decode()
        length, start = struct.unpack_from("<QI", d, s + 40)
        print(name, length, hashlib.sha256(d[start:start + length]).hexdigest()[:16] if start else "-")
    at += size
