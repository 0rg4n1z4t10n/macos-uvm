#!/usr/bin/env python3
"""kext-facts.py KERNEL BUNDLE...: what the kernel file's driver list says of these bundles: when and for what they are loaded."""
import re, struct, sys
import xml.etree.ElementTree as ET

with open(sys.argv[1], "rb") as f:
    k = f.read()
at, text = 32, None
for _ in range(struct.unpack_from("<I", k, 16)[0]):
    cmd, size = struct.unpack_from("<2I", k, at)
    if cmd == 0x19 and k[at + 8:at + 24].rstrip(b"\0") == b"__PRELINK_INFO":
        for s in range(struct.unpack_from("<I", k, at + 64)[0]):
            sect = at + 72 + 80 * s
            if k[sect:sect + 16].rstrip(b"\0") == b"__info":
                _, n, off = struct.unpack_from("<2QI", k, sect + 32)
                text = k[off:off + n].split(b"\0")[0]
    at += size
if text is None:
    sys.exit("no driver list")
ids = {}


def value(e):
    if "IDREF" in e.attrib:
        return ids[e.attrib["IDREF"]]
    if e.tag == "dict":
        v = {c.text if "IDREF" not in c.attrib else ids[c.attrib["IDREF"]]: value(d) for c, d in zip(e[::2], e[1::2])}
    elif e.tag == "array":
        v = [value(c) for c in e]
    elif e.tag == "integer":
        v = int(e.text, 0)
    elif e.tag in ("true", "false"):
        v = e.tag == "true"
    else:
        v = e.text or ""
    if "ID" in e.attrib:
        ids[e.attrib["ID"]] = v
    return v


root = ET.fromstring(re.sub(rb"<!DOCTYPE[^>]*>", b"", text))
root = value(root[0] if root.tag == "plist" else root)
for b in root.get("_PrelinkInfoDictionary", root) if isinstance(root, dict) else root:
    if b.get("CFBundleIdentifier") in sys.argv[2:]:
        print("KEXT %s %s, required: %s, matching: %s, needs: %s, yes to: %s" % (b["CFBundleIdentifier"], b.get("CFBundleVersion"), b.get("OSBundleRequired"),
              b.get("IOKitPersonalities"), ", ".join(sorted(b.get("OSBundleLibraries", {}))), ", ".join(sorted(k for k, v in b.items() if v is True))))
