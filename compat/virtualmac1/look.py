#!/usr/bin/env python3
"""look.py BUILD PATTERN...: names and sizes in a build's system disk under the folders where a program for virtual Macs may lie."""
import json, re, struct, sys, time
from apfs import Disk, Volume
from image import Image

FOLDERS = ["/System/Library/Frameworks/Virtualization.framework", "/System/Library/Frameworks/Hypervisor.framework", "/System/Library/Frameworks/ParavirtualizedGraphics.framework", "/System/Library/Kernels", "/usr/standalone"]
LISTS = ["/System/Library/Extensions", "/System/Library/PrivateFrameworks", "/System/Library/Frameworks", "/System/Library/CoreServices", "/usr/libexec", "/System/Library/dyld", "/Library/Apple/System/Library/CoreServices", "/System/DriverKit/System/Library/DriverExtensions"]
NAME = re.compile(r"vma\d|vmapple|virtual|virtio|avp|paravirt|gic|genericpcie|hypervisor|vmm|dyld_shared|coretypes|restore|psci|pl0\d\d|vsock", re.I)
MACHINES = {0x01000007: "x86_64", 0x0100000C: "arm64"}


def slices(b):
    if b[:4] == b"\xca\xfe\xba\xbe":
        n, = struct.unpack_from(">I", b, 4)
        return [MACHINES.get(c, hex(c)) + ("e" if c == 0x0100000C and s & 0xFF == 2 else "") for c, s, *_ in (struct.unpack_from(">5I", b, 8 + 20 * i) for i in range(n))]
    if b[:4] == b"\xcf\xfa\xed\xfe":
        c, s = struct.unpack_from("<2I", b, 4)
        return [MACHINES.get(c, hex(c)) + ("e" if c == 0x0100000C and s & 0xFF == 2 else "")]


def volume(build):
    e = next(e for e in json.load(open("images.json")) if e["build"] == build)
    im = Image(e["url"])
    disks = sorted(((s, f) for f, (m, p, s, a) in im.files.items() if f.endswith((".dmg", ".dmg.aea")) and not m), reverse=True)
    size, name = disks[0]
    at = im.files[name][3]
    h = im.part(at, 30)
    at += 30 + sum(struct.unpack_from("<2H", h, 26))
    if name.endswith(".aea"):
        from aea import Covered
        return e, im, Volume(Covered(im.part, at))
    return e, im, Volume(Disk(im.part, at, size))


def open_disk(im, name):
    h = im.part(im.files[name][3], 30)
    at = im.files[name][3] + 30 + sum(struct.unpack_from("<2H", h, 26))
    if name.endswith(".aea"):
        from aea import Covered
        return Volume(Covered(im.part, at))
    return Volume(Disk(im.part, at, im.files[name][2]))


def cryptex(im):
    """The disk that has had the shared cache since macOS 13, or None."""
    import plistlib
    for i in plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"]:
        p = i["Manifest"].get("Cryptex1,SystemOS", {}).get("Info", {}).get("Path")
        if p and im.files[im.under + p][0] == 0:
            return open_disk(im, im.under + p)


if __name__ == "__main__":
    t = time.time()
    e, im, v = volume(sys.argv[1])
    LISTS = LISTS[:2]
    FOLDERS = [f for f in FOLDERS if "standalone" not in f]
    print("##", e["version"], e["build"], v.name, "sealed" if v.sealed else "", [n for n, _ in v.vols])
    for l in LISTS:
        try:
            d = v.dir(v.find(l)[0])
        except FileNotFoundError:
            continue
        hits = sorted(n for n in d if NAME.search(n))
        print(l, len(d), hits)
        if l.endswith("Extensions"):
            for n in hits:
                if n.endswith(".kext"):
                    FOLDERS.append(l + "/" + n)
    for f in FOLDERS:
        try:
            for p, o, k in v.walk(f):
                if k == 8 and "/_CodeSignature/" not in p and not p.endswith((".bridgesupport", "version.plist", ".tbd")) and "/Headers/" not in p and ".lproj/" not in p:
                    n = v.size(o)
                    b = v.content(o) if n < 8 << 20 and "/MacOS/" in p else b""
                    print(p, n, slices(b) or "")
        except FileNotFoundError:
            print("none", f)
    print("read", im.read >> 20, "MB", round(time.time() - t), "s")
