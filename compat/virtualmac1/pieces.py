#!/usr/bin/env python3
"""pieces.py BUILD: are all drivers of the first kernel for virtual Macs (macOS 12.0 beta 1, kernelcache.release.vma1) on this build's disk, built for Apple silicon? With the devices that its virtual platform driver waits for."""
import json, plistlib, re, struct, sys
from image import Image
from look import slices, volume
from parts import im4p

o = next(e for e in json.load(open("otas.json")) if e["build"] == "21A5248p")
im = Image(o["url"])
k, _ = im4p(im.file("kernelcache.release.vma1"))
p, want = 32, []
for _ in range(struct.unpack_from("<I", k, 16)[0]):
    c, s = struct.unpack_from("<2I", k, p)
    if c == 0x80000035:
        want.append(k[p + struct.unpack_from("<I", k, p + 24)[0]:p + s].split(b"\0")[0].decode())
    p += s
print("drivers in 12.0 beta 1's collection:", len(want))
e, _, v = volume(sys.argv[1])
have, todo = {}, ["/System/Library/Extensions"]
while todo:
    at = todo.pop()
    for n in v.dir(v.find(at)[0]):
        if not n.endswith(".kext"):
            continue
        at2 = at + "/" + n
        d = v.dir(v.find(at2)[0])
        base = at2 + "/Contents" if "Contents" in d else at2
        inner = v.dir(v.find(base)[0])
        if "Info.plist" not in inner:
            continue
        try:
            i = plistlib.loads(v.open(base + "/Info.plist"))
        except Exception as x:
            print("  unread", at2, repr(x)[:80])
            continue
        x = i.get("CFBundleExecutable")
        exe = (base + "/MacOS/" if "MacOS" in inner else base + "/") + x if x else None
        have[i.get("CFBundleIdentifier")] = (at2, exe)
        if "PlugIns" in inner:
            todo.append(base + "/PlugIns")
print("##", e["version"], e["build"], len(have), "drivers on disk")
missing, other = [], []
for w in want:
    if w.startswith("com.apple.kernel"):
        continue
    if w not in have:
        missing.append(w)
        continue
    at, exe = have[w]
    if exe:
        from apfs import File
        a = slices(File(v, v.find(exe)[0]).read(0, 4096))
        if not a or "arm64e" not in a:
            other.append((w, a))
print("missing", missing)
print("not for Apple silicon", other)
i = plistlib.loads(v.open("/System/Library/Extensions/AppleVirtualPlatform.kext/Contents/Info.plist"))
print("platform waits for", {k: x.get("IONameMatch") or x.get("IOPCIPrimaryMatch") or x.get("IOVirtIOPrimaryMatch") for k, x in i["IOKitPersonalities"].items()})
