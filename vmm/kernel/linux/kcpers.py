#!/usr/bin/env python3
"""kcpers.py KC : what a collection's property lists cost the kernel: bytes, bundles, driver descriptions per provider class,
descriptions that wait on IOResources, and bundles loaded early by the boot thread. Reads only the lists, needs no Apple tool."""
import sys, struct, collections, importlib.util
d = open(sys.argv[1], "rb").read(); p = 32; blob = b""
for _ in range(struct.unpack_from("<I", d, 16)[0]):
    c, n = struct.unpack_from("<II", d, p)
    if c == 0x19 and d[p + 8:p + 24].rstrip(b"\0") == b"__PRELINK_INFO":
        o, l = struct.unpack_from("<QQ", d, p + 40); blob = d[o:o + l].rstrip(b"\0")
    p += n
import xml.etree.ElementTree as ET
def val(e, ids):
    if "IDREF" in e.attrib: return ids[e.attrib["IDREF"]]
    if e.tag == "dict": it = iter(e); v = {k.text: val(x, ids) for k, x in zip(it, it)}
    elif e.tag == "array": v = [val(x, ids) for x in e]
    elif e.tag in ("true", "false"): v = e.tag == "true"
    else: v = (e.text or "").strip()
    if "ID" in e.attrib: ids[e.attrib["ID"]] = v
    return v
r = ET.fromstring(blob); kx = val(r[0] if r.tag == "plist" else r, {})["_PrelinkInfoDictionary"]
per = [(k["CFBundleIdentifier"], n, q) for k in kx for n, q in (k.get("IOKitPersonalities") or {}).items()]
print(f"{len(blob)} bytes of lists, {len(kx)} bundles, {len(per)} driver descriptions")
print("by provider class:", collections.Counter(str(q.get("IOProviderClass")) for _, _, q in per).most_common(12))
print("by bundle:", collections.Counter(b for b, _, _ in per).most_common(12))
print("loaded by the boot thread:", [k["CFBundleIdentifier"] for k in kx if k.get("AppleSecurityExtension") is True or k["CFBundleIdentifier"].startswith("com.apple.kec.")])
print("on IOResources:"); [print("  %-50s waits for %s" % (b, q.get("IOResourceMatch", "nothing"))) for b, _, q in sorted(per, key=lambda x: str(x[2].get("IOResourceMatch"))) if q.get("IOProviderClass") == "IOResources"]
