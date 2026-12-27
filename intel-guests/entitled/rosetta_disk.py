#!/usr/bin/env python3
"""rosetta_disk.py BUILD: the disk of its own that Rosetta has since macOS 27, by the restore image's manifest: every file on it by name and size, and the texts in it that speak of whole systems."""
import plistlib, re, struct, sys
from look import open_disk, volume

e, im, v = volume(sys.argv[1])
print("##", e["version"], e["build"], flush=True)
paths = {}
for i in plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"]:
    for k, m in i["Manifest"].items():
        p = m.get("Info", {}).get("Path", "")
        if re.search("osetta", k):
            paths.setdefault(p, set()).add(k)
print("PARTS", {p: (sorted(k), im.files.get(im.under + p, (0, 0, 0))[2]) for p, k in paths.items()})
oid, kind = v.find("/System/Cryptexes/Rosetta")
print("LINK", {n: x for n, x in v.xattrs(oid).items()})
for p in sorted(p for p in paths if p.endswith((".dmg", ".aea"))):
    way, packed, size, at = im.files[im.under + p]
    head = im.part(at, 30)
    at += 30 + sum(struct.unpack_from("<2H", head, 26))
    print("STORED", way, packed, size, im.part(at, 64).hex(" ", 4), im.part(at + size - 512, 32).hex(" ", 4) if not way else "", flush=True)
    w = open_disk(im, im.under + p)
    print("DISK", p, w.name, [n for n, _ in w.vols], flush=True)
    for f, o, k in w.walk("/"):
        n = w.size(o) if k == 8 else 0
        print("FILE", f, n or k, flush=True)
        if k == 8 and 4096 < n < 64 << 20 and not re.search(r"dyld_shared_cache|\.map$|\.png$", f):
            try:
                t = {m.group().decode() for m in re.finditer(rb"[ -~]{6,200}", w.content(o))}
                print("  TEXTS", sorted(x for x in t if re.search(r"runtime_system|system_arm|system_x86|/usr/local|EL1|ttbr|hypervisor|cr3|page.?table", x))[:40])
            except ValueError as x:
                print("  not read", x)
