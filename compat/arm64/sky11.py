#!/usr/bin/env python3
"""sky11.py BUILD: how the window server of a macOS 11 for Apple silicon could draw where no Metal driver for a VM exists. Reads the full system's arm64e library cache: which drawing libraries it holds, and which short words of the window
server and of Core Animation speak of drawing without Metal, of displays and of virtual displays. Names only."""
import re, struct, sys
from look import volume, slices

e, im, v = volume(sys.argv[1])
print("##", e["version"], e["build"])
ext = "/System/Library/Extensions"
for n in sorted(v.dir(v.find(ext)[0])):
    if n.endswith((".bundle", ".plugin")) or re.search("aravirt|Framebuffer|CLCD|Display|AGX|Graphics", n):
        archs = ""
        for sub in (f"/Contents/MacOS/{n.rsplit('.', 1)[0]}", f"/{n.rsplit('.', 1)[0]}"):
            try:
                b = v.open(ext + "/" + n + sub)
                archs = slices(b) or ""
                break
            except Exception:
                pass
        if "arm64e" in archs or "arm64" in archs or not archs:
            print("  ", n, archs)
for f in ("/System/Library/Frameworks/OpenGL.framework/Versions/A/Resources", "/System/Library/Frameworks/Metal.framework/Versions/A", "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/Resources"):
    try:
        for p, o, k in v.walk(f):
            if k == 8 and not re.search(r"\.lproj|_CodeSignature|\.plist|\.tbd|Headers", p):
                print("  ", p, v.size(o), slices(v.content(o)[:4096]) or "")
    except FileNotFoundError:
        print("none", f)
path = "/System/Library/dyld/dyld_shared_cache_arm64e"
b = v.open(path)
print("cache %.0f MB" % (len(b) / 1e6))
at, count = struct.unpack_from("<2I", b, 16)
maps = [struct.unpack_from("<3Q2I", b, at + 32 * i) for i in range(count)]
place = lambda va: next(o + va - a for a, s, o, _, _ in maps if a <= va < a + s)
at, count = struct.unpack_from("<2I", b, 24)
images = {}
for i in range(count):
    va, _, _, name, _ = struct.unpack_from("<3Q2I", b, at + 32 * i)
    images[b[name:b.find(b"\0", name)].decode()] = va
print(count, "libraries, for drawing:", [i.replace("/System/Library/", "") for i in sorted(images) if re.search(r"GLRend|GLEngine|SoftwareRend|LLVMCont|SimDriver|MTL|/Metal|SwiftShader|CoreDisplay|IOMobileFramebuffer|SkyLight|IOAccel|IOGPU|aravirt|DisplayServices|VirtualDisplay|AGX", i)])
for lib, words in (("/SkyLight.framework/", r"oftware|GLRend|fallback|without.{0,20}(GPU|Metal|accel)|no.{0,12}(GPU|Metal|accel|device)|irtual|MTL|Metal|MobileFramebuffer|headless|OpenGL|offline"),
                   ("/QuartzCore.framework/", r"oftware|SW_|fallback|CA_[A-Z_]*(METAL|GL|SOFT)|no.{0,12}(GPU|Metal|device)"),
                   ("/CoreDisplay.framework/", r"irtual|oftware|headless|MobileFramebuffer|Metal"), ("/Metal.framework/", r"METAL_[A-Z_]+|oftware|accelerator|Failed to find")):
    for i in images:
        if lib not in i:
            continue
        p = place(images[i])
        q, said = p + 32, []
        for _ in range(struct.unpack_from("<I", b, p + 16)[0]):
            c, s = struct.unpack_from("<2I", b, q)
            if c == 0x19:
                for k in range(struct.unpack_from("<I", b, q + 64)[0]):
                    sect, seg, va, size = struct.unpack_from("<16s16s2Q", b, q + 72 + 80 * k)
                    if sect.rstrip(b"\0") in (b"__cstring", b"__objc_classname", b"__objc_methname"):
                        o = place(va)
                        said += [t.decode("latin1") for t in b[o:o + size].split(b"\0") if 5 < len(t) < 110 and re.search(words, t.decode("latin1"))]
            q += s
        print("==", i.rsplit("/", 1)[-1], len(said), "words")
        for t in sorted(set(said))[:170]:
            print("   ", t.replace("\n", " "))
