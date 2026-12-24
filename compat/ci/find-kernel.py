#!/usr/bin/env python3
"""find-kernel.py ROOT: the file that a recovery system's boot loader takes the kernel from."""
import os, sys

root = sys.argv[1]
order = ["BootKernelExtensions.kc", "prelinkedkernel", "immutablekernel", "kernelcache"]
found = []
for folder, _, files in os.walk(root):
    for f in files:
        p = os.path.join(folder, f)
        # 7z leaves the contents of hard links in the volume's private folder.
        linked = "HFS+ Private Data" in folder
        if os.path.islink(p) or os.path.getsize(p) < 5 << 20 or not (f in order or linked):
            continue
        with open(p, "rb") as fh:
            b = fh.read(16)
        if b[:4] in (b"comp", b"\xca\xfe\xba\xbe") and f in order or b[:4] == b"comp" or b[:4] == b"\xcf\xfa\xed\xfe" and b[12] in (2, 12):
            found.append((order.index(f) if f in order else 9, p))
if not found:
    sys.exit("no kernel file")
print(min(found)[1])
