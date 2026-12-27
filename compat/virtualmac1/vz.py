#!/usr/bin/env python3
"""vz.py BUILD: what each half (Apple silicon, Intel) of Virtualization.framework and its helper know of macOS as a guest: class names, start-up files, models."""
import re, struct, sys
from apfs import Cache
from look import MACHINES, volume

WORD = re.compile(rb"mac|efi|boot|platform|rom\b|smbios|acpi|board|nvram|avp|vmapple|ecid|serialnumber|hardwaremodel|osx|darwin|bios|\.fd|\.bin|\.sb|firmware|entitle|com\.apple\.", re.I)
FRAME = "/System/Library/Frameworks/Virtualization.framework/Versions/A/"
HELPER = FRAME + "XPCServices/com.apple.Virtualization.VirtualMachine.xpc/Contents/MacOS/com.apple.Virtualization.VirtualMachine"


def strings(b):
    return {m.group().decode() for m in re.finditer(rb"[ -~]{4,160}", b)}


e, im, v = volume(sys.argv[1])
print("##", e["version"], e["build"])
b = v.open(HELPER)
if b[:4] == b"\xca\xfe\xba\xbe":
    parts = [(MACHINES.get(c, hex(c)), b[o:o + s]) for c, _, o, s, _ in (struct.unpack_from(">5I", b, 8 + 20 * i) for i in range(struct.unpack_from(">I", b, 4)[0]))]
else:
    parts = [("one", b)]
sets = {a: {s for s in strings(p) if WORD.search(s.encode()) and not re.search(r"NSt3|_ZN|^_?Z|N\d", s)} for a, p in parts}
for a in sets:
    others = set().union(*(sets[x] for x in sets if x != a))
    print("helper", a, "alone", sorted(sets[a] - others)[:150])
print("helper both", sorted(set.intersection(*sets.values()))[:150])
for a, p in parts:
    print("helper kinds", a, sorted({m.group(1).decode() for m in re.finditer(rb"VirtualMachineConfiguration\d+((?:\d*[A-Za-z]+\d*){1,4})E", p)})[:60])
for arch in ("arm64e", "x86_64"):
    c = Cache(v, "/System/Library/dyld/dyld_shared_cache_" + arch)
    t = c.text(next(p for p in c.images if p.endswith("/Virtualization")))
    s = strings(t)
    print("framework", arch, len(t), "classes", sorted(x for x in s if re.fullmatch(r"_?VZ[A-Za-z0-9]+", x)))
    print("framework", arch, "texts", sorted(x for x in s if WORD.search(x.encode()) and not re.search(r"NSt3|_ZN|^_?Z|^_?VZ|N\d", x))[:120])
print("read", im.read >> 20, "MB")
