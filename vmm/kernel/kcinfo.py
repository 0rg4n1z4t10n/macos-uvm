#!/usr/bin/env python3
"""List a kernel collection: each entry's name, UUID and size, and the size of the
kext property lists the kernel parses at boot.

Usage: kcinfo.py KC [--kdk DIR] [--names]
With --kdk, says whether the kit's kernel has the same UUID."""
import argparse, os, struct, sys

ap = argparse.ArgumentParser()
ap.add_argument("kc")
ap.add_argument("--kdk")
ap.add_argument("--names", action="store_true")
a = ap.parse_args()


def commands(data, off):
    ncmds, = struct.unpack_from("<I", data, off + 16)
    p = off + 32
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, p)
        yield cmd & 0x7fffffff, p, size
        p += size


def describe(data, off):
    uuid, segs = "-", []
    for cmd, p, size in commands(data, off):
        if cmd == 0x1b:
            uuid = data[p + 8:p + 24].hex()
        elif cmd == 0x19:
            name = data[p + 8:p + 24].rstrip(b"\0").decode()
            segs.append((name,) + struct.unpack_from("<4Q", data, p + 24))
    return uuid, segs


def thin(data):
    if data[:4] in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"):
        wide = data[3] == 0xbf
        for i in range(struct.unpack_from(">I", data, 4)[0]):
            f = struct.unpack_from(">iiQQII" if wide else ">iiIII", data, 8 + i * (32 if wide else 20))
            if f[0] == 0x01000007:
                return data[f[2]:f[2] + f[3]]
    return data


data = open(a.kc, "rb").read()
magic, _, _, ftype = struct.unpack_from("<IiiI", data, 0)
if magic != 0xfeedfacf or ftype != 12:
    sys.exit("%s: not a kernel collection (magic %#x type %d)" % (a.kc, magic, ftype))
uuid, segs = describe(data, 0)
print("%s: %.1f MB, uuid %s" % (os.path.basename(a.kc), len(data) / 1e6, uuid))
for s in segs:
    print("  %-18s vm %#x size %8.2f MB file %8.2f MB" % (s[0], s[1], s[2] / 1e6, s[4] / 1e6))
entries = []
for cmd, p, size in commands(data, 0):
    if cmd == 0x35:
        vm, fileoff, stroff = struct.unpack_from("<QQI", data, p + 8)
        name = data[p + stroff:p + size].split(b"\0")[0].decode()
        u, es = describe(data, fileoff)
        entries.append((name, u, sum(s[2] for s in es if s[0] != "__LINKEDIT")))
print("entries: %d" % len(entries))
for name, u, sz in entries if a.names else [e for e in entries if e[0] == "com.apple.kernel"]:
    print("  %-60s %s %9.1f KB" % (name, u, sz / 1024))
if a.kdk:
    k = thin(open(os.path.join(a.kdk, "System/Library/Kernels/kernel"), "rb").read())
    ku = describe(k, 0)[0]
    kernel = dict((n, u) for n, u, _ in entries).get("com.apple.kernel")
    print("kit's kernel uuid %s: %s" % (ku, "same as the collection's" if ku == kernel else "DIFFERENT"))
