#!/usr/bin/env python3
"""small-system.py URL: what Apple's small server system holds. Reads single places of its image over the network and prints names and sizes only."""
import importlib.util
import pathlib
import plistlib
import re
import sys

here = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("pieces", here / "pieces.py")
pieces = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pieces)
parts = pieces.parts
parts.IMAGE = sys.argv[1]


def main():
    total, start = parts.size_of(parts.IMAGE), parts.get(parts.IMAGE, 0, 64)
    print("size %.1f MB, starts with %s %r" % (total / 1e6, start[:16].hex(), start[:8]))
    if start[:4] != b"PK\x03\x04":
        return
    files = parts.entries()
    for name, (way, packed, full, _) in sorted(files.items(), key=lambda e: -e[1][2])[:60]:
        print("%9.1f MB  %9.1f MB  way %d  %s" % (full / 1e6, packed / 1e6, way, name))
    for one in plistlib.loads(parts.read(files["BuildManifest.plist"]))["BuildIdentities"]:
        info = one["Info"]
        print("==", info.get("DeviceClass"), info.get("Variant"), info.get("RestoreBehavior"), info.get("BuildNumber"), info.get("OSVarContentSize"))
        for name, part in sorted(one["Manifest"].items()):
            path = part.get("Info", {}).get("Path")
            if path and re.search("Cryptex|^OS$|SystemVolume|TrustCache|Kernel|RamDisk", name):
                print("  %-44s %9.1f MB  %s" % (name, files.get(path, (0, 0, 0))[2] / 1e6, path))


main()
