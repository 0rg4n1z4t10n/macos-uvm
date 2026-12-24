#!/usr/bin/env python3
"""Addresses of kernel symbols inside a kernel collection, taken from a KDK
kernel (or its dSYM) of the same build: each symbol keeps its offset within
its segment, and the collection's kernel has the same segments elsewhere.
Usage: kdkaddr.py KDK_KERNEL_OR_DWARF KC SYMBOL..."""
import struct, subprocess, sys

def segments(buf, off):
    n = struct.unpack_from("<I", buf, off + 16)[0]
    p, out = off + 32, {}
    for _ in range(n):
        cmd, size = struct.unpack_from("<II", buf, p)
        if cmd == 0x19:
            name = buf[p + 8:p + 24].split(b"\0")[0].decode()
            vmaddr, vmsize = struct.unpack_from("<QQ", buf, p + 24)
            out[name] = (vmaddr, vmsize)
        p += size
    return out

kdk_path, kc_path, names = sys.argv[1], sys.argv[2], sys.argv[3:]
kdk = open(kdk_path, "rb").read()
kc = open(kc_path, "rb").read()
kseg = segments(kdk, 0)
n = struct.unpack_from("<I", kc, 16)[0]
p, kernel_off = 32, None
for _ in range(n):
    cmd, size = struct.unpack_from("<II", kc, p)
    if cmd == 0x80000035:
        vmaddr, fileoff, idoff = struct.unpack_from("<QQI", kc, p + 8)
        if kc[p + idoff:p + size].split(b"\0")[0] == b"com.apple.kernel":
            kernel_off = fileoff
    p += size
cseg = segments(kc, kernel_off)
syms = {}
for line in subprocess.run(["nm", kdk_path], capture_output=True, text=True).stdout.splitlines():
    f = line.split()
    if len(f) == 3:
        syms.setdefault(f[2], int(f[0], 16))
for name in names:
    a = syms.get(name)
    if a is None:
        print("%s missing" % name)
        continue
    seg = next((s for s, (v, z) in kseg.items() if v <= a < v + z), None)
    if seg is None or seg not in cseg:
        print("%s %#x: no matching segment" % (name, a))
        continue
    kc_va = cseg[seg][0] + a - kseg[seg][0]
    print("%s %#x %s -> kc %#x phys %#x" % (name, a, seg, kc_va, kc_va - 0xffffff8000000000))
