#!/usr/bin/env python3
"""What a kernel collection's property lists hold: kcplist.py KC [WORD ...]
Prints the bundles without code, and for each WORD the driver personalities that mention it.
kcplist.py KC --needs LIST prints what the bundles in LIST link against that LIST leaves out."""
import struct
import sys
import xml.etree.ElementTree as ET


def prelink_info(data):
    p = 32
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        cmd, size = struct.unpack_from("<II", data, p)
        if cmd == 0x19 and data[p + 8:p + 24].rstrip(b"\0") == b"__PRELINK_INFO":
            off, length = struct.unpack_from("<QQ", data, p + 40)
            return data[off:off + length].rstrip(b"\0")
        p += size
    sys.exit("no __PRELINK_INFO")


def value(e, ids):
    if "IDREF" in e.attrib:
        return ids[e.attrib["IDREF"]]
    if e.tag == "dict":
        it = iter(e)
        v = {k.text: value(x, ids) for k, x in zip(it, it)}
    elif e.tag == "array":
        v = [value(x, ids) for x in e]
    elif e.tag in ("true", "false"):
        v = e.tag == "true"
    else:
        v = (e.text or "").strip()
    if "ID" in e.attrib:
        ids[e.attrib["ID"]] = v
    return v


root = ET.fromstring(prelink_info(open(sys.argv[1], "rb").read()))
info = value(root[0] if root.tag == "plist" else root, {})
kexts = info["_PrelinkInfoDictionary"]
if sys.argv[2:3] == ["--needs"]:
    kept = set(open(sys.argv[3]).read().split())
    left_out = {k["CFBundleIdentifier"] for k in kexts if ".kpi." not in k["CFBundleIdentifier"]} - kept
    for k in kexts:
        needs = left_out & (set(k.get("OSBundleLibraries") or {}) | set(k.get("OSBundleLibraries_x86_64") or {}))
        if k["CFBundleIdentifier"] in kept:
            for n in sorted(needs):
                print(n, k["CFBundleIdentifier"])
    sys.exit()
print("%d bundles, %d without code" % (len(kexts), sum("CFBundleExecutable" not in k for k in kexts)))
print("without code:", " ".join(sorted(k["CFBundleIdentifier"] for k in kexts if "CFBundleExecutable" not in k)))
for word in sys.argv[2:]:
    for k in kexts:
        for n, p in (k.get("IOKitPersonalities") or {}).items():
            if word in str(p):
                print("%s: %s in %s, class %s, provider %s" % (word, n, k["CFBundleIdentifier"], p.get("IOClass"), p.get("IOProviderClass")))
        if word in k["CFBundleIdentifier"]:
            print("%s: OSBundleRequired %s, %d personalities" % (k["CFBundleIdentifier"], k.get("OSBundleRequired"), len(k.get("IOKitPersonalities") or {})))
