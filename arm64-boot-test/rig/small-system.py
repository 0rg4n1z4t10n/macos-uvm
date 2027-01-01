#!/usr/bin/env python3
"""small-system.py IMAGE: what Apple's small server system holds: sizes, services, programs and kernel extensions. Prints names and sizes only."""
import collections
import importlib.util
import os
import pathlib
import plistlib
import re
import struct
import sys
import traceback

here = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("pieces", here / "pieces.py")
pieces = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pieces)
parts = pieces.parts
parts.IMAGE = sys.argv[1]
image = open(parts.IMAGE, "rb")
parts.size_of = os.path.getsize


def local(_, start=0, length=-1):
    image.seek(start)
    return image.read(length)


parts.get = local
WHEN = ["RunAtLoad", "KeepAlive", "MachServices", "LaunchEvents", "Sockets", "StartInterval", "StartCalendarInterval", "WatchPaths", "LaunchOnlyOnce", "Disabled", "EnableTransactions", "EnablePressuredExit"]


def unpack(packed):
    """What an Image4 payload holds."""
    import liblzfse
    at = packed.find(b"bvx")
    if at < 0 or at > 400:
        at = packed.find(b"\xcf\xfa\xed\xfe")
        return packed[at:]
    return liblzfse.decompress(packed[at:])


def extensions(name, kernel):
    at = kernel.find(b"<key>_PrelinkInfoDictionary")
    at = max(kernel.rfind(b"<dict", 0, at), 0) if at > 0 else kernel.find(b"_PrelinkInfoDictionary")
    text = kernel[at:kernel.find(b"\0", at)].decode(errors="replace")
    ids = []
    for one in re.finditer(r"<key>CFBundleIdentifier</key><string[^>]*>([^<]+)<", text):
        if one[1] not in ids:
            ids.append(one[1])
    print("## %s: %.1f MB open, %d names" % (name, len(kernel) / 1e6, len(ids)))
    print(" ".join(sorted(ids)))


def volume(name, entry):
    _, packed, _, offset = entry
    n, extra = struct.unpack("<HH", local(0, offset + 26, 4))
    base = offset + 30 + n + extra
    a = pieces.Sealed(lambda at, size: local(0, base + at, size))
    print("## %s: open %.1f MB, packed %.1f MB, first %r" % (name, a.size / 1e6, a.packed / 1e6, a.at(0, 40)))
    return pieces.Volume(a.at)


def folder(v, path, least=0):
    id = v.find(path)
    if not id:
        return print("missing", path)
    rows = []
    for name, below, kind in v.names(id):
        rows.append((*pieces.weigh(v, below), name) if kind in (4, 8) else (0, 0, name))
    print("## %s: %d entries" % (path, len(rows)))
    for files, size, name in sorted(rows, key=lambda r: -r[1]):
        if size >= least:
            print("%9.2f MB %6d  %s" % (size / 1e6, files, name))


def services(v, path):
    id = v.find(path)
    if not id:
        return print("missing", path)
    print("## services in", path)
    keys = collections.Counter()
    for name, below, kind in sorted(v.names(id)):
        if not name.endswith(".plist"):
            print("other", name)
            continue
        job = plistlib.loads(v.content(below))
        keys.update(job.keys())
        mode = ["%s=%s" % (k, str(job[k]).replace(" ", "")) for k in job if "BootMode" in k or "RequiredBy" in k or "LimitLoad" in k]
        program = job.get("Program") or (job.get("ProgramArguments") or ["?"])[0]
        print(name[:-6], "|", program, "|", ",".join(k for k in WHEN if job.get(k)), "|", " ".join(mode))
    print("keys", " ".join("%s:%d" % k for k in keys.most_common()))


def attempt(what, *more):
    try:
        return what(*more)
    except Exception:
        traceback.print_exc(file=sys.stdout)


def main():
    files = parts.entries()
    manifest = plistlib.loads(parts.read(files["BuildManifest.plist"]))
    one = [b for b in manifest["BuildIdentities"] if b["Info"].get("DeviceClass", "").startswith("vresearch")][0]
    path = {k: p["Info"]["Path"] for k, p in one["Manifest"].items() if p.get("Info", {}).get("Path")}
    print("version", manifest.get("ProductVersion"), manifest.get("ProductBuildVersion"))
    v = attempt(volume, "system", files[path["OS"]])
    if v:
        print("volume", v.name, v.files, "files")
        attempt(folder, v, "/")
        attempt(folder, v, "/System/Library", .5)
        attempt(folder, v, "/System/Library/Frameworks")
        attempt(folder, v, "/System/Library/PrivateFrameworks", .3)
        for p in ["/usr/libexec", "/usr/sbin", "/usr/bin", "/sbin", "/bin", "/System/Library/CoreServices", "/System/Library/Caches", "/System/Library/Caches/com.apple.dyld", "/System/Cryptexes", "/System/Library/Filesystems"]:
            attempt(folder, v, p)
        for p in ["/System/Library/LaunchDaemons", "/System/Library/LaunchAgents", "/System/Library/NanoLaunchDaemons", "/System/Library/xpc", "/System/Library/LaunchAngels"]:
            attempt(services, v, p)
    attempt(lambda: extensions("kernel of the VM", unpack(parts.read(files[path["KernelCache"]]))))
    for k in ["StaticTrustCache", "RestoreTrustCache"]:
        raw = parts.read(files[path[k]])
        print("##", k, len(raw), "bytes")


main()
