#!/usr/bin/env python3
"""note11.py BUILD LIBRARY CODE...: which functions of a library write these trace codes (hex), and who calls those functions. Names only."""
import struct, sys
from look import volume
lib11 = {"__name__": "lib11"}
exec(open("lib11.py").read().split("\n_, im, v = volume")[0], lib11)
_, _, v = volume(sys.argv[1])
l = lib11["Library"](lib11["Held"](v, "/System/Library/dyld/dyld_shared_cache_arm64e"), sys.argv[2])
base, code = l.section("__TEXT,__text")
words = struct.unpack("<%dI" % (len(code) // 4), code)
starts = [x for x in l.starts if base <= x < base + len(code)]
import bisect
name = lambda va: "%s +%#x" % ((lambda s: (l.names[s], va - s))(starts[bisect.bisect_right(starts, va) - 1]))
calls = {}
for i, w in enumerate(words):
    if w >> 26 in (0x25, 5):
        off = w & 0x3FFFFFF
        calls.setdefault(base + 4 * (i + (off - (1 << 26) if off >> 25 else off)), []).append(base + 4 * i)
for want in (int(x, 16) for x in sys.argv[3:]):
    hits = set()
    for i, w in enumerate(words):
        if w & 0xFFE00000 == 0x72A00000 and w >> 5 & 0xFFFF == want >> 16:
            low = next((words[j] >> 5 & 0xFFFF for j in range(i - 1, max(i - 8, 0), -1) if words[j] & 0xFFE0001F == 0x52800000 | w & 31), None)
            low = next((words[j] >> 5 & 0xFFFF for j in range(i - 1, max(i - 8, 0), -1) if words[j] & 0xFFE0001F == 0x52800000 | w & 31), None) if low is None else low
            if low is not None and low & ~3 == want & 0xFFFC:
                hits.add(base + 4 * i)
    print("%#x" % want, [name(h) for h in sorted(hits)])
    for s in {starts[bisect.bisect_right(starts, h) - 1] for h in hits}:
        print("   ", l.names[s], "is called by", [name(c) for c in calls.get(s, [])][:12])
