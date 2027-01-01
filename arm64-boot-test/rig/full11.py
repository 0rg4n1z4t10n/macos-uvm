#!/usr/bin/env python3
"""full11.py VERSION LIBRARY COMPAT OUT: what starting all of a macOS 11 rests on, read from Apple's image on Linux: the tools on its own restore disk, and where its Metal looks for a card's driver.
The arguments are card.py's. Names and sizes only."""
import ctypes
import faulthandler
import os
import re
import struct
import sys
import time

import card

faulthandler.dump_traceback_later(100, repeat=True)
began = time.time()
c, im, vol = card.c, *card.volume(card.version)
m = __import__("plistlib").loads(im.file("BuildManifest.plist"))
one = next(i for i in m["BuildIdentities"] if i["Info"]["DeviceClass"] == "j274ap" and i["Info"]["RestoreBehavior"] == "Erase")
b = im.file(one["Manifest"]["RestoreRamDisk"]["Info"]["Path"])
at = b.index(b"rdsk") + 4
at += 2 + b[at + 1]
size = b[at + 1] & 127
start, size = at + 2 + size, int.from_bytes(b[at + 2:at + 2 + size], "big")
disk = b[start:start + size]
table, size = disk[512:520], size - max(0, disk.find(b"NXSB") - 32)
disk = disk[len(disk) - size:]
print(card.version, "restore disk", size >> 20, "MB,", disk[32:36], "behind", table)
pieces = card.READ(lambda _, a, to, n: a + n <= size and bool(ctypes.memmove(to, disk[a:a + n], n)))
own = c.volume_open(ctypes.cast(pieces, ctypes.c_void_p), None)
os.makedirs("/tmp/one", exist_ok=True)
tools = "/System/Library/Filesystems/apfs.fs/Contents/Resources/"
for f in (tools + "newfs_apfs", tools + "apfs_sealvolume", "/usr/sbin/mtree", "/sbin/newfs_apfs"):
    for name, v in (("restore disk", own), ("system", vol.value)):
        n = c.volume_copy(ctypes.c_void_p(v), f.encode(), b"/tmp/one/file") if v else None
        print("  ", f, "on the", name, n, "after %.0f s" % (time.time() - began))

print("  ", "sandbox rules", c.volume_copy(vol, b"/System/Library/Sandbox/Profiles", b"/tmp/one/rules"))
for folder, _, files in os.walk("/tmp/one/rules"):
    for n in files:
        for t in open(os.path.join(folder, n), errors="replace"):
            if re.search("GPUBundles|Library/Extensions", t):
                print("     ", n, t.strip()[:120])

f = ctypes.c_void_p(c.volume_file_open(vol, card.CACHE.encode()))


def read(at, n):
    to = ctypes.create_string_buffer(n)
    assert c.volume_file_read(f, ctypes.c_uint64(at), to, ctypes.c_size_t(n))
    return to.raw


head = read(0, 0x200)
maps, nmaps, images, nimages = struct.unpack_from("<4I", head, 16)
maps = [struct.unpack_from("<3Q", read(maps, 32 * nmaps), 32 * i) for i in range(nmaps)]
place = lambda a: next(o + a - v for v, n, o in maps if v <= a < v + n)
table = read(images, 32 * nimages)
names = {}
for i in range(nimages):
    a, _, _, p, _ = struct.unpack_from("<3Q2I", table, 32 * i)
    if i < 3000 and a:
        names[a] = p
print("  ", len(names), "libraries, names at", min(names.values()), "to", max(names.values()))
held = {}


def text(p):
    k = p >> 18
    if k not in held:
        held[k] = read(k << 18, (1 << 18) + 300)
    return held[k][p & 0x3ffff:].split(b"\0", 1)[0].decode("latin1")


for a, p in names.items():
    name = text(p)
    if not re.search(r"^/usr/lib/|/(IOAccelerator|OpenCL|CoreGraphics|CoreServices|CarbonCore|LaunchServices|Foundation|OpenGL|libGPUSupport\w*.dylib|libCoreVMClient.dylib|libGFXShared.dylib)$", name):
        continue
    h = read(place(a), 0x8000)
    q = 32
    for _ in range(struct.unpack_from("<I", h, 16)[0]):
        kind, n = struct.unpack_from("<2I", h, q)
        if kind == 0x19:
            for s in range(struct.unpack_from("<I", h, q + 64)[0]):
                sect = h[q + 72 + 80 * s:q + 152 + 80 * s]
                if sect[:16].rstrip(b"\0") in (b"__cstring",):
                    v, z = struct.unpack_from("<2Q", sect, 32)
                    said = {t.decode("latin1") for t in read(place(v), z).split(b"\0") if re.search(rb"GPUBundles|Library/Extensions|ccelerator bundle", t)}
                    if said: print("  ", name, sect[:16].rstrip(b"\0").decode(), sorted(t[:90] for t in said)[:40])
        q += n
sys.stdout.flush()
os._exit(0)
