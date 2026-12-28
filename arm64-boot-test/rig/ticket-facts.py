#!/usr/bin/env python3
"""ticket-facts.py: what a ticket from Apple's signing service would name for a VM of some macOS versions: the names, numbers and rules in the restore image's manifest. Hashes are printed as their length only."""
import importlib.util
import pathlib
import plistlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("apple_parts", HERE / "apple-parts.py")
parts = importlib.util.module_from_spec(spec)
spec.loader.exec_module(parts)


def short(v):
    if isinstance(v, bytes):
        return "%d bytes" % len(v)
    if isinstance(v, dict):
        return "{" + ", ".join("%s: %s" % (k, short(w)) for k, w in sorted(v.items())) + "}"
    if isinstance(v, list):
        return "[" + ", ".join(short(w) for w in v) + "]"
    return str(v)


for line in (HERE / "../versions.txt").read_text().splitlines():
    version, build, parts.IMAGE = line.split()
    if version not in sys.argv[1:]:
        continue
    manifest = plistlib.loads(parts.read(parts.entries()["BuildManifest.plist"]))
    print("==", version, build, {k: short(v) for k, v in manifest.items() if k != "BuildIdentities"})
    seen = set()
    for one in manifest["BuildIdentities"]:
        if "vma2" not in one["Info"].get("DeviceClass", ""):
            continue
        print("-- identity:", short({k: v for k, v in one["Info"].items()}))
        print("   itself:", short({k: v for k, v in one.items() if k not in ("Info", "Manifest")}))
        for name, part in sorted(one["Manifest"].items()):
            text = "   %s: %s" % (name, short({k: v for k, v in part.items() if k != "Info"} | {"rules": part.get("Info", {}).get("RestoreRequestRules", [])}))
            if text not in seen:
                print(text)
            seen.add(text)
