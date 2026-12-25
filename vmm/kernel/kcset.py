#!/usr/bin/env python3
"""Work out which kexts a kernel collection needs: the bundle ids in LIST plus
everything they depend on, from a Kernel Debug Kit's Info.plist files.

Usage: kcset.py KDKROOT LIST [--out FILE]
LIST has one bundle id per line (# comments). FILE gets the full set. Prints each
kext's code size and what pulled it in, and exits 1 if LIST names one the kit lacks."""
import argparse, os, plistlib, sys

ap = argparse.ArgumentParser()
ap.add_argument("kdk")
ap.add_argument("list")
ap.add_argument("--out")
a = ap.parse_args()
root = os.path.join(a.kdk, "System/Library/Extensions")
kexts = {}
for d, dirs, files in os.walk(root):
    if d.endswith(".kext"):
        for p in ("Contents/Info.plist", "Info.plist"):
            f = os.path.join(d, p)
            if os.path.exists(f):
                info = plistlib.load(open(f, "rb"))
                exe = os.path.join(os.path.dirname(f), "MacOS" if "Contents" in p else "", info.get("CFBundleExecutable", "-"))
                kexts[info["CFBundleIdentifier"]] = (info, exe, d)
                break
libs = lambda i: set(i.get("OSBundleLibraries", {})) | set(i.get("OSBundleLibraries_x86_64", {}))
kpi = lambda b: b.startswith("com.apple.kpi.") or b.startswith("com.apple.kernel")
want = [l.split("#")[0].strip() for l in open(a.list)]
want = [w for w in want if w]
missing = [w for w in want if w not in kexts]
why, queue = {w: "listed" for w in want if w in kexts}, [w for w in want if w in kexts]
while queue:
    b = queue.pop(0)
    for l in sorted(libs(kexts[b][0])):
        if l in why or kpi(l):
            continue
        if l not in kexts:
            print("  (not in the kit: %s, needed by %s)" % (l, b))
            why[l] = None
            continue
        why[l] = b
        queue.append(l)
why = {k: v for k, v in why.items() if v}
size = lambda b: os.path.getsize(kexts[b][1]) if os.path.exists(kexts[b][1]) else 0
for b in sorted(why, key=size, reverse=True):
    print("  %-58s %8d KB  %s" % (b, size(b) // 1024, why[b]))
print("%d kexts listed, %d in all, %d KB of binaries (all architectures)" % (len(want), len(why), sum(map(size, why)) // 1024))
if a.out:
    open(a.out, "w").write("\n".join(sorted(why)) + "\n")
for m in missing:
    near = [k for k in kexts if m.split(".")[-1].lower() in k.lower()][:6]
    print("MISSING in the kit: %s (close: %s)" % (m, " ".join(near) or "none"))
sys.exit(1 if missing else 0)
