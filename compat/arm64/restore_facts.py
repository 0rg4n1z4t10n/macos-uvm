#!/usr/bin/env python3
"""restore_facts.py BUILD...: what Apple's restore image gives a virtual Mac for a whole system: names and sizes of the parts, from the image's list of contents and its manifest. Nothing encrypted is opened."""
import json, plistlib, sys
from image import Image
for b in sys.argv[1:]:
    e = next(e for e in json.load(open("images.json")) if e["build"] == b); im = Image(e["url"])
    ids = plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"]
    vm = [i for i in ids if i["Info"]["DeviceClass"].lower().startswith("vma2")]
    print("##", e["version"], b, "image %.1f GB," % (sum(v[1] for v in im.files.values()) / 1e9), len(ids), "identities,", len(vm), "for a VM:", sorted({i["Info"]["Variant"] for i in vm})[:6])
    if not vm: continue
    i = next((i for i in vm if "Erase" in i["Info"]["Variant"] or "Customer" in i["Info"]["Variant"]), vm[0])
    parts = {}
    for k, v in i["Manifest"].items():
        p = v.get("Info", {}).get("Path")
        if p and im.under + p in im.files: parts[k] = (p.split("/")[-1], im.files[im.under + p][1], im.files[im.under + p][2])
    seen = set()
    for k, (p, a, z) in sorted(parts.items(), key=lambda x: -x[1][2]):
        if p in seen or z < 3e5 and not any(w in k for w in ("Hash", "Trust", "Canonical", "SEP", "Policy")): continue
        seen.add(p); print("   %-52s %9.1f MB  %s" % (k, z / 1e6, p.split(".", 1)[-1][:40]))
    print("   other parts:", sorted(k for k in i["Manifest"] if k not in parts)[:30], "| Info:", {k: i["Info"][k] for k in i["Info"] if "Size" in k or "Minimum" in k or "Partition" in k})
