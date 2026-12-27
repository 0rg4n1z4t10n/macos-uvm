#!/usr/bin/env python3
"""inodes.py APFS NAME...: the flags of files in an APFS volume, by the last part of their name, read from the records of its files. 0x80000 is "restricted", the mark of System Integrity Protection; 0x20 is "compressed"."""
import collections, mmap, struct, sys

with open(sys.argv[1], "rb") as f:
    b = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
for name in sys.argv[2:]:
    n, p, seen = name.encode() + b"\0", -1, collections.Counter()
    while (p := b.find(n, p + 1)) >= 0:
        for exts in range(1, 9):
            v = p - (92 + 4 + 4 * exts)
            if v < 0 or struct.unpack_from("<H", b, v + 92)[0] != exts or b[v + 96] != 4 or struct.unpack_from("<H", b, v + 98)[0] != len(n):
                continue
            flags, uid, gid, mode = struct.unpack_from("<3IH", b, v + 68)
            seen["flags %#x uid %d gid %d mode %o" % (flags, uid, gid, mode)] += 1
    print(name, "|", "; ".join("%s (%d)" % x for x in seen.most_common(5)) or "no record")
