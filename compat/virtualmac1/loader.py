#!/usr/bin/env python3
"""loader.py BUILD [shipped]: joins the VM kernel with its drivers and gives it to the boot test's own loader, with this release's own recovery disk. Also reads the drivers once more with the program for the Mac. SHIPPED takes the kernel collection for a VM that a later release brings, to compare. Runs nothing of Apple's."""
import ctypes, json, os, pathlib, plistlib, struct, subprocess, sys
from image import Image
from kexts import arm64e, chosen, drivers
from look import volume
from parts import im4p
from same import LOOSE, join

BRANCH, HERE = "claude/apple-silicon-boot-wmwqgu", os.getcwd()
src = pathlib.Path("/tmp/boot")
src.mkdir(exist_ok=True)
subprocess.run(f"git fetch -q --depth 1 origin {BRANCH} && git -C $(git rev-parse --show-toplevel) archive FETCH_HEAD arm64-boot-test/src vmm/hv/src | tar x -C {src}", shell=True, check=True)
subprocess.run(["patch", "-s", "-p1", "-d", src, "-i", f"{HERE}/pieces-11.patch"], check=True)
s = f"{src}/arm64-boot-test/src"
code_sum = subprocess.run([f"{s}/list-code.sh"], capture_output=True, text=True, check=True).stdout.strip()
flags = ["cc", "-std=gnu11", "-O2", "-w", f'-DLIST_CODE="{code_sum}"', "-I", s, "-I", f"{src}/vmm/hv/src/include", "-I", HERE]
common = [f"{s}/{x}.c" for x in ("loader", "dt", "shorten")] + [f"{src}/vmm/hv/src/lib/firmware/kctrim.c", "own_tree.c"]
subprocess.run(flags + ["-o", "/tmp/place11", "place11.c"] + common + ["-lcrypto"], check=True)
subprocess.run(flags + ["-shared", "-fPIC", "-o", "/tmp/udif.so", "udif.c", f"{s}/pieces.c", "aes_linux.c", "lzvn.c", "-lcrypto"], check=True)

if sys.argv[2:] == ["shipped"]:
    im = Image(next(x for x in json.load(open("images.json")) if x["build"] == sys.argv[1])["url"])
    pick = next(i for i in plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"] if i["Info"]["DeviceClass"] == "vma2macosap" and i["Info"]["RestoreBehavior"] == "Erase")["Manifest"]
    for part, name in (("KernelCache", "kernel"), ("RestoreTrustCache", "trustcache"), ("RestoreRamDisk", "ramdisk")):
        open(f"/tmp/{name}.raw", "wb").write(im4p(im.file(pick[part]["Info"]["Path"]))[0])
    sys.exit(subprocess.run(["/tmp/place11", "/tmp/kernel.raw", "/tmp/trustcache.raw", "/tmp/ramdisk.raw"]).returncode)

e, im, v = volume(sys.argv[1])
have = drivers(v)
names = chosen(have)
k = join(v, "kernel.release.vmapple", names, have)
open("/tmp/kernel.raw", "wb").write(k)
manifest = plistlib.loads(im.file("BuildManifest.plist"))
pick = next(i for i in manifest["BuildIdentities"] if i["Info"]["DeviceClass"] == "j274ap" and i["Info"]["RestoreBehavior"] == "Erase")["Manifest"]
sizes = {}
for part, name in (("RestoreRamDisk", "ramdisk"), ("RestoreTrustCache", "trustcache")):
    d, tag = im4p(im.file(pick[part]["Info"]["Path"]))
    open(f"/tmp/{name}.raw", "wb").write(d)
    sizes[name] = im.files[pick[part]["Info"]["Path"]][1]
    print(name, pick[part]["Info"]["Path"], tag, len(d), d[:16].hex())
print("system", pick["OS"]["Info"]["Path"])
subprocess.run(["/tmp/place11", "/tmp/kernel.raw", "/tmp/trustcache.raw", "/tmp/ramdisk.raw"], check=False)

print("list of drivers:")
top = "/System/Library/Extensions/"
lines = [f"{n} {have[n]['path'][len(top):]}{' loose' * (n in LOOSE)}" for n in names]
print("\n".join("LIST " + x for x in lines))

from apfs import lzfse
import zlib
READ = ctypes.CFUNCTYPE(ctypes.c_bool, ctypes.c_void_p, ctypes.c_uint64, ctypes.c_void_p, ctypes.c_size_t)
CODE = ctypes.CFUNCTYPE(ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t)
l = ctypes.CDLL("/tmp/udif.so")
l.udif_open.restype = l.volume_open.restype = ctypes.c_void_p
l.udif_open.argtypes = [READ, ctypes.c_void_p, ctypes.c_uint64]
l.volume_open.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
l.volume_copy.argtypes, l.volume_copy.restype = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p], ctypes.c_long
total = [0, 0]


def read(_, at, to, n):
    b = v.disk.part(v.disk.base + at, n)
    total[0] += n
    total[1] += 1
    ctypes.memmove(to, b, n)
    return len(b) == n


def code(f):
    def run(to, size, at, n):
        try:
            b = f(ctypes.string_at(at, n), size)
        except Exception as x:
            print("unpacking", repr(x)[:100])
            return 0
        if len(b) != size:
            print("unpacked to", len(b), "of", size, "from", n, ctypes.string_at(at, 16).hex(), ctypes.string_at(at + n - 16, 16).hex())
        ctypes.memmove(to, b, min(len(b), size))
        return len(b)
    return CODE(run)


keep = READ(read), code(lzfse), code(lambda b, n: zlib.decompress(b, -15))
ctypes.c_void_p.in_dll(l, "piece_lzfse").value = ctypes.cast(keep[1], ctypes.c_void_p).value
ctypes.c_void_p.in_dll(l, "piece_zlib").value = ctypes.cast(keep[2], ctypes.c_void_p).value
u = l.udif_open(keep[0], None, im.files[pick["OS"]["Info"]["Path"]][2])
w = u and l.volume_open(ctypes.cast(l.udif_read, ctypes.c_void_p), u)
print("disk open", bool(u), "volume open", bool(w))
os.makedirs("/tmp/ext", exist_ok=True)
if "read" in sys.argv:
    for f in ("ALF.kext/Contents/Info.plist", "ALF.kext/Contents/_CodeSignature/CodeResources"):
        o = v.find(top + f)[0]
        a = v.xattrs(o)
        print("types", hex(struct.unpack_from("<I", v.raw_super, 116)[0]), hex(struct.unpack_from("<I", v.raw_super, 1040)[0]), list(v.extents(v.inode(o)[0]))[:3])
        print(f, "size", v.size(o), {k: (x if isinstance(x, int) else str(x)[:80]) for k, x in a.items()} if isinstance(a, dict) else str(a)[:300])
        print("copied", l.volume_copy(w, (top + f).encode(), b"/tmp/ext/one"))
    sys.exit()
files = 0
for t in sorted({x.split(" ")[1].split("/")[0] for x in lines}) if w else []:
    n = l.volume_copy(w, (top + t).encode(), f"/tmp/ext/{t}".encode())
    if n < 0:
        print("FAILED", t)
    files += n
if w:
    print("kernel", l.volume_copy(w, b"/System/Library/Kernels/kernel.release.vmapple", b"/tmp/ext/kernel.release.vmapple"))
    same = sum(open("/tmp/ext/" + have[n]["exe"][len(top):], "rb").read() == v.open(have[n]["exe"]) for n in names if have[n]["exe"] and "OSKernelResource" not in have[n]["info"])
    print("files", files, "programs the same", same, "kernel the same", open("/tmp/ext/kernel.release.vmapple", "rb").read() == v.open("/System/Library/Kernels/kernel.release.vmapple"))
print("fetched for the drivers", total[0] >> 20, "MB in", total[1], "requests; besides", {a: b >> 20 for a, b in sizes.items()}, "MB")
