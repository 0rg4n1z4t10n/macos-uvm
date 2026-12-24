#!/usr/bin/env python3
"""pages.py FILE...: where the pages lie that a guest of 4 GB used for the first time (UVM_VMM_TOUCHED)."""
import collections, sys

WHERE = ((0x100000, 0x4300000, "collection"), (0x3a000000, 0x3f400000, "disk buffers and other early memory"), (0, 1 << 30, "rest of the first GB"),
         (1 << 30, 1 << 32, "1 to 4 GB"), (0x13d000000, 1 << 36, "page structs and buckets"), (1 << 32, 1 << 36, "above 4 GB"))
for name in sys.argv[1:]:
    with open(name) as f:
        pages = [int(line, 16) for line in f if line.strip()]
    n = collections.Counter(next(what for lo, hi, what in WHERE if lo <= p < hi) for p in pages)
    print(name.rsplit("/", 1)[-1], len(pages), ", ".join(f"{what} {n[what]}" for _, _, what in WHERE if n[what]))
