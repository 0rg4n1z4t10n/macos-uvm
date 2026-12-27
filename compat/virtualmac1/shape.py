#!/usr/bin/env python3
"""shape.py BUILD: how the VM kernel, a few drivers and the same release's own collection for a real Mac are laid out, and which libraries the drivers for a VM name."""
import collections, json, plistlib, struct, sys
from apfs import File
from image import Image
from kexts import drivers, wanted
from look import volume
from parts import im4p

NAMES = {0x19: "SEGMENT", 2: "SYMTAB", 0xB: "DYSYMTAB", 5: "UNIXTHREAD", 0x1B: "UUID", 0x1E: "SPLIT", 0x80000034: "FIXUPS", 0x80000033: "TRIE", 0x26: "STARTS", 0x29: "DATA_IN_CODE", 0x32: "BUILD", 0x1D: "SIGNATURE", 0x80000035: "ENTRY", 0x2A: "SOURCE"}


def shape(b, base=0, entries=False):
    kind, n, _, flags = struct.unpack_from("<4I", b, base + 12)
    print("  type", kind, "commands", n, "flags", hex(flags), "subtype", hex(struct.unpack_from("<I", b, base + 8)[0]))
    p, found = base + 32, []
    for _ in range(n):
        c, s = struct.unpack_from("<2I", b, p)
        if c == 0x19:
            name = b[p + 8:p + 24].rstrip(b"\0").decode()
            va, vs, fo, fs, mx, ini, ns, fl = struct.unpack_from("<4Q4I", b, p + 24)
            print(f"  {name:18} {va:x} +{vs:x} file {fo:x} +{fs:x} prot {ini}/{mx} flags {fl:x} " + " ".join(b[p + 72 + 80 * i:p + 88 + 80 * i].rstrip(b"\0").decode() + "/" + hex(struct.unpack_from("<I", b, p + 72 + 80 * i + 64)[0]) for i in range(ns)))
        elif c == 0x80000035:
            found.append(b[p + struct.unpack_from("<I", b, p + 24)[0]:p + s].split(b"\0")[0].decode())
        else:
            extra = ""
            if c in (0x1E, 0x80000034, 0x26, 0x29, 0x1D):
                at, size = struct.unpack_from("<2I", b, p + 8)
                extra = f"{at:x} +{size:x} begins {b[at:at + 28].hex()}"
                if c == 0x80000034 and size:
                    so, = struct.unpack_from("<I", b, at + 4)
                    for i in range(struct.unpack_from("<I", b, at + so)[0]):
                        o, = struct.unpack_from("<I", b, at + so + 4 + 4 * i)
                        if o:
                            z, page, form, off, lim, count = struct.unpack_from("<IHHQIH", b, at + so + o)
                            extra += f"\n      segment {i} page {page:x} form {form} at {off:x} pages {count}"
            elif c == 0xB:
                extra = str(struct.unpack_from("<18I", b, p + 8))
            elif c == 2:
                extra = str(struct.unpack_from("<4I", b, p + 8))
            print("  ", NAMES.get(c, hex(c)), extra)
        p += s
    return found


e, im, v = volume(sys.argv[1])
print("##", e["version"], e["build"])
for n in ("kernel.release.vmapple", "kernel.release.t8101"):
    print(n)
    shape(v.open("/System/Library/Kernels/" + n))
have, want = drivers(v), wanted()
for w in ("com.apple.driver.AppleVirtIO", "com.apple.iokit.IOPCIFamily", "com.apple.kec.corecrypto"):
    d = have[w]
    print(w, d["path"], d["exe"])
    shape(v.open(d["exe"]))
name = next(n for n in im.files if "kernelcache.release.mac13g" in n or "kernelcache.release.mac13" in n or "kernelcache.release.j274" in n) if any("kernelcache.release" in n for n in im.files) else None
print("collections", [n for n in im.files if "kernelcache" in n])
k, _ = im4p(im.file(name))
print(name, len(k))
l = shape(k)
print("  entries", len(l), "without a driver on disk:", [x for x in l if x not in have])
gone = [w for w in want if w not in have]
print("wanted", len(want), "missing", gone)
use = {w: have[w] for w in want if w in have}
libs = collections.defaultdict(list)
for w, d in use.items():
    for x in {**d["info"].get("OSBundleLibraries", {}), **d["info"].get("OSBundleLibraries_arm64", {}), **d["info"].get("OSBundleLibraries_arm64e", {})}:
        if x not in use and not x.startswith("com.apple.kpi."):
            libs[x].append(w)
print("libraries named and not among them:")
for x, l in libs.items():
    print("  ", x, "on disk" if x in have else "NOT ON DISK", have.get(x, {}).get("exe"), "for", l)
print("read", im.read >> 20, "MB")
