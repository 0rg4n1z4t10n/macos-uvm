#!/usr/bin/env python3
"""Name the kext and nearest symbol for addresses in a kernel collection
(loaded at its link address, as -f kcboot does), or print a symbol's address.
Usage: kcsym.py KC ADDR|SYMBOL|/REGEX..."""
import bisect, struct, sys

kc = open(sys.argv[1], "rb").read()

def commands(off):
    n = struct.unpack_from("<I", kc, off + 16)[0]
    p = off + 32
    for _ in range(n):
        cmd, size = struct.unpack_from("<II", kc, p)
        yield cmd, p
        p += size

entries = []
for cmd, p in commands(0):
    if cmd == 0x80000035:
        vmaddr, fileoff, idoff = struct.unpack_from("<QQI", kc, p + 8)
        size = struct.unpack_from("<I", kc, p + 4)[0]
        entries.append((kc[p + idoff:p + size].split(b"\0")[0].decode(), fileoff))

ranges, syms = [], []
for name, off in entries:
    for cmd, p in commands(off):
        if cmd == 0x19:
            vmaddr, vmsize = struct.unpack_from("<QQ", kc, p + 24)
            if vmsize:
                ranges.append((vmaddr, vmaddr + vmsize, name, kc[p + 8:p + 24].split(b"\0")[0].decode()))
        elif cmd == 0x2:
            symoff, nsyms, stroff, strsize = struct.unpack_from("<IIII", kc, p + 8)
            for i in range(nsyms):
                strx, typ, sect, desc, value = struct.unpack_from("<IBBHQ", kc, symoff + 16 * i)
                if typ & 0x0e == 0x0e and value:
                    s = kc[stroff + strx:stroff + strx + 200].split(b"\0")[0].decode(errors="replace")
                    syms.append((value, s))
syms.sort()
keys = [s[0] for s in syms]
print("%d symbols" % len(syms))
byname = {n: v for v, n in syms}
for a in sys.argv[2:]:
    if a.startswith("/"):
        import re
        rx = re.compile(a[1:])
        for v, n in syms:
            if rx.search(n):
                r = next(("%s" % x[2] for x in ranges if x[0] <= v < x[1]), "?")
                print("%#x %s  (%s)" % (v, n, r))
        continue
    if not a.startswith("0x"):
        print("%s = %#x" % (a, byname.get(a, 0)))
        continue
    addr = int(a, 16)
    r = next(("%s %s" % (x[2], x[3]) for x in ranges if x[0] <= addr < x[1]), "outside the collection")
    i = bisect.bisect_right(keys, addr) - 1
    s = "%s+%#x" % (syms[i][1], addr - syms[i][0]) if i >= 0 else "?"
    print("%#x: %s, %s" % (addr, r, s))
