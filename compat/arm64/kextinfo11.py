#!/usr/bin/env python3
"""kextinfo11.py BUILD KEXT...: what each driver matches and needs, and for which processors it's built."""
import plistlib, sys
from look import volume, slices
_, im, v = volume(sys.argv[1])
for k in sys.argv[2:]:
    p = "/System/Library/Extensions/" + k
    try:
        try:
            i = plistlib.loads(v.open(p + "/Contents/Info.plist"))
        except FileNotFoundError:
            i = plistlib.loads(v.open(p + "/Info.plist"))
    except FileNotFoundError:
        print("none", k)
        continue
    try:
        b = slices(v.open(p + "/Contents/MacOS/" + i.get("CFBundleExecutable", "")))
    except Exception:
        b = "no program"
    print("==", k, i.get("CFBundleIdentifier"), i.get("CFBundleVersion"), b)
    for key, x in i.items():
        if key.startswith("OSBundleLibraries") or key == "OSBundleRequired":
            print("  ", key, x)
    for n, x in list(i.get("IOKitPersonalities", {}).items())[:16] + list(i.get("IOKitPersonalities_arm64e", {}).items())[:6]:
        print("  ", n, {a: b for a, b in x.items() if not isinstance(b, (bytes, dict)) and len(str(b)) < 120})
