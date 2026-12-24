#!/usr/bin/env python3
"""kclist.py KC [OUT]: the counts that decide what a trim is worth, and drivers whose bundle is not listed (they would stall)."""
import collections, struct, sys
import xml.etree.ElementTree as ET
d = open(sys.argv[1], "rb").read(); p = 32; text = b""
for _ in range(struct.unpack_from("<I", d, 16)[0]):
    c, n = struct.unpack_from("<II", d, p)
    if c == 0x19 and d[p + 8:p + 24].rstrip(b"\0") == b"__PRELINK_INFO":
        o, l = struct.unpack_from("<QQ", d, p + 40); text = d[o:o + l].split(b"\0")[0]
    p += n
if len(sys.argv) > 2: open(sys.argv[2], "wb").write(text + b"\0")
ids, used = text.count(b' ID="'), {x.split(b'"')[0] for x in text.split(b' IDREF="')[1:]}
print(f"{len(text)} bytes, {text.count(b'<key>')} keys, {ids} IDs, {len(used)} of them used, {text.count(b' IDREF=')} IDREFs")
seen = {}
def val(e):
    if "IDREF" in e.attrib: return seen[e.attrib["IDREF"]]
    if e.tag == "dict": it = iter(e); v = {k.text: val(x) for k, x in zip(it, it)}
    else: v = [val(x) for x in e] if e.tag in ("array", "set") else e.tag == "true" if e.tag in ("true", "false") else (e.text or "").strip()
    if "ID" in e.attrib: seen[e.attrib["ID"]] = v
    return v
r = ET.fromstring(text); k = val(r[0] if r.tag == "plist" else r)["_PrelinkInfoDictionary"]; have = {x["CFBundleIdentifier"] for x in k}
per = [(x["CFBundleIdentifier"], n, q) for x in k for a in ("", "_x86_64") for n, q in (x.get("IOKitPersonalities" + a) or {}).items()]
print(f"{len(k)} bundles, {len(per)} personalities:", collections.Counter(str(q.get("IOProviderClass")) for _, _, q in per).most_common(20))
size = collections.Counter(); [size.update({n: len(str(v))}) for x in k for n, v in x.items()]
print("text per key, roughly:", size.most_common(20))
gone = [(b, n, q.get("CFBundleIdentifierKernel", q.get("CFBundleIdentifier"))) for b, n, q in per if q.get("CFBundleIdentifierKernel", q.get("CFBundleIdentifier", b)) not in have]
print("naming a bundle that is not listed:", gone or "none")
print("libraries not listed:", sorted({(x["CFBundleIdentifier"], l) for x in k for l in x.get("OSBundleLibraries") or {} if l not in have}) or "none")
for c in ("IOResources", "IOPlatformExpertDevice", "IOACPIPlatformDevice", "IOPCIDevice"):
    print(c + ":", " ".join(sorted({b.replace("com.apple.", "") + ("" if q.get("IOMatchCategory") is None else "/" + str(q["IOMatchCategory"])) for b, n, q in per if q.get("IOProviderClass") == c})))
wants = lambda q: q["IOResourceMatch"] if isinstance(q.get("IOResourceMatch"), list) else [q.get("IOResourceMatch")]
print("start only after bsd_autoconf (IOBSD):", " ".join(sorted({f'{q.get("IOClass")}<{q.get("IOProviderClass")}{"+" + "+".join(m for m in wants(q) if m != "IOBSD") if len(wants(q)) > 1 else ""}' for b, n, q in per if "IOBSD" in wants(q)})))
