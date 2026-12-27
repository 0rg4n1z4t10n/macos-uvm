#!/usr/bin/env python3
"""info.py BUILD: what this release's own collection for a real Mac says about its drivers, and how the VM kernel's list of names is written."""
import plistlib, re, struct, sys
from kexts import drivers
from look import volume
from parts import im4p


def segment(b, name):
    p = 32
    for _ in range(struct.unpack_from("<I", b, 16)[0]):
        c, s = struct.unpack_from("<2I", b, p)
        if c == 0x19 and b[p + 8:p + 24].rstrip(b"\0") == name:
            at, n = struct.unpack_from("<2Q", b, p + 40)
            return b[at:at + n]
        p += s


if __name__ == "__main__":
    e, im, v = volume(sys.argv[1])
    k, _ = im4p(im.file(sorted(n for n in im.files if "kernelcache.release" in n)[0]))
    t = segment(k, b"__PRELINK_INFO").rstrip(b"\0")
    print("info", len(t), t[:300], "...", t[-900:])
    print("tags", {m: t.count(m) for m in set(re.findall(rb"<[a-z]+[ />]", t))})
    i = plistlib.loads(t)
    print("keys", {a: (type(b).__name__, b if not isinstance(b, (list, dict)) else len(b)) for a, b in i.items()})
    l = i["_PrelinkInfoDictionary"]
    have = drivers(v)
    print(len(l), "of them without a program:", [x["CFBundleIdentifier"] for x in l if "_PrelinkExecutableLoadAddr" not in x or "_PrelinkExecutableSize" not in x])
    for x in l:
        if x["CFBundleIdentifier"] in ("com.apple.kernel", "com.apple.kpi.bsd", "com.apple.iokit.IOPCIFamily", "com.apple.kpi.private"):
            print({a: b for a, b in x.items() if a != "IOKitPersonalities"})
    odd = 0
    for x in l:
        d = have.get(x["CFBundleIdentifier"])
        y = {a: b for a, b in x.items() if not a.startswith("_Prelink")}
        if not d or y != d["info"]:
            odd += 1
            print("differs", x["CFBundleIdentifier"], sorted(a for a in set(y) | set(d["info"] if d else {}) if y.get(a) != (d["info"].get(a) if d else 0))[:8])
    s = segment(v.open("/System/Library/Kernels/kernel.release.vmapple"), b"__LINKINFO").rstrip(b"\0")
    print("names", len(s), s[:200])
    q = plistlib.loads(s)
    print(q.keys(), [(a["CFBundleIdentifier"], a.get("OSBundleCompatibleVersion"), len(a["Symbols"]), sum("AliasTarget" in b for b in a["Symbols"]), sum("SymbolPrefix" in b for b in a["Symbols"])) for a in q["SymbolsSets"]])
