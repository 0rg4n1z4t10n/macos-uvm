#!/usr/bin/env python3
"""changed.py BUILD: the drivers whose description in Apple's collection isn't the one on the disk."""
import plistlib, sys
from info import segment
from kexts import drivers
from look import volume
from parts import im4p

e, im, v = volume(sys.argv[1])
a, _ = im4p(im.file(sorted(n for n in im.files if "kernelcache.release" in n)[0]))
info = plistlib.loads(segment(a, b"__PRELINK_INFO").rstrip(b"\0"))["_PrelinkInfoDictionary"]
have = drivers(v)
for x in info:
    d = have.get(x["CFBundleIdentifier"])
    if d and x.get("OSBundleLibraries") != d["info"].get("OSBundleLibraries"):
        print(x["CFBundleIdentifier"], x["_PrelinkBundlePath"], x.get("_PrelinkExecutableRelativePath"), "| on disk", d["path"], d["exe"])
        print("  Apple", x.get("OSBundleLibraries"))
        print("  disk", {k: y for k, y in d["info"].items() if k.startswith("OSBundle") or "_arm" in k or "_x86" in k})
        print("  files", [p for p, _, k in v.walk(d["path"]) if k == 8])
