#!/usr/bin/env python3
"""The kernel's messages from a copy of guest memory (UVM_VMM_MEMDUMP): msgbuf.py MEM
Only for the direct boot, where the kernel's static data sits at its link address minus 0xffffff8000000000."""
import mmap, struct, sys

BASE = 0xffffff8000000000
with open(sys.argv[1], "rb") as f:
    mem = mmap.mmap(f.fileno(), 0, prot=mmap.PROT_READ)
best, at = b"", mem.find(b"\x61\x30\x06\x00")
while at >= 0:
    if at + 24 <= len(mem):
        _, size, end, _, buf = struct.unpack_from("<4iQ", mem, at)
        pa = buf - BASE
        if 0 < size <= 1 << 24 and 0 <= end <= size and 0 < pa and pa + size <= len(mem):
            text = (mem[pa + end:pa + size] + mem[pa:pa + end]).replace(b"\0", b"")
            best = max(best, text, key=len)
    at = mem.find(b"\x61\x30\x06\x00", at + 4, 1 << 30)
print(best.decode("utf-8", "replace") or "no message buffer found")
