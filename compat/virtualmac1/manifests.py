#!/usr/bin/env python3
"""manifests.py IMAGES OUT: which restore images or whole updates on Apple's server name a virtual Mac, and how: file names in the image, identities in its manifest, products and boards in Restore.plist. Names and numbers only."""
import concurrent.futures, json, plistlib, re, sys, urllib.error
from image import Image

NAME = re.compile(r"vma\d*(macos)?(ap)?\b|vma\d|vmac|vmapple|virtual|avp|vphone|vresearch", re.I)


def texts(o, path=""):
    if isinstance(o, dict):
        for k, v in o.items():
            yield path, str(k)
            yield from texts(v, path + "/" + str(k))
    elif isinstance(o, list):
        for i, v in enumerate(o):
            yield from texts(v, path + "[]")
    elif isinstance(o, str):
        yield path, o


def look(e):
    out = {k: e[k] for k in ("version", "build", "date")}
    try:
        im = Image(e["url"])
        n = len(im.under)
        out["files"] = sorted(f[n:] for f in im.files if NAME.search(f[n:]))
        out["disks"] = {f[n:]: (m, s) for f, (m, p, s, a) in im.files.items() if f.endswith((".dmg", ".aea")) and s > 1 << 28}
        man = plistlib.loads(im.file("BuildManifest.plist"))
        out["products"] = [p for p in man.get("SupportedProductTypes", []) if NAME.search(p)]
        out["identities"] = sorted({(i["Info"]["DeviceClass"], i.get("ApChipID", ""), i.get("ApBoardID", ""), i.get("Ap,ProductType", ""), i.get("Ap,Target", ""), i["Info"].get("Variant", ""), i["Manifest"].get("KernelCache", {}).get("Info", {}).get("Path", "")) for i in man["BuildIdentities"] if any(NAME.search(t) for _, t in texts({"i": i["Info"], **{k: v for k, v in i.items() if isinstance(v, str)}}))})
        out["all"] = sorted({i["Info"]["DeviceClass"] for i in man["BuildIdentities"]})
        out["manifest"] = sorted({t for _, t in texts(man) if NAME.search(t)})
        for f in im.files:
            if f[n:] == "Restore.plist":
                r = plistlib.loads(im.file("Restore.plist"))
                out["restore"] = sorted({p + ": " + t for p, t in texts(r) if NAME.search(t)})
                out["maps"] = [m for m in r.get("DeviceMap", []) if NAME.search(str(m))]
        out["read"] = im.read
    except urllib.error.HTTPError as x:
        out["gone"] = x.code
    except Exception as x:
        out["error"] = repr(x)[:200]
    return out


with concurrent.futures.ThreadPoolExecutor(12) as pool, open(sys.argv[2], "w") as f:
    for r in pool.map(look, json.load(open(sys.argv[1]))):
        f.write(json.dumps(r) + "\n")
