#!/usr/bin/env python3
"""apps.py BUNDLED.JSON > app/apps-known.h: the apps with a window that each version's recovery holds, by the catalogue that was read from Apple's own images (docs/apps)."""
import json, sys

places = {"/System/Installation/CDIS/": "own screen", "/System/Library/CoreServices/": "part"}
lines = []
for a in json.load(open(sys.argv[1])):
    if a["kind"] != "app" or a["system"] == "full":
        continue
    kind = next((k for p, k in places.items() if a["path"].startswith(p) and "/" not in a["path"][len(p):]), "app")
    lines.append((-float(a["macos"].split(".")[0]), a["macos"], a["name"], kind, a["path"], a["state"]["recovery"]))
print("/* Made by rig/apps.py from docs/apps/bundled.json. Version, kind, name, place, and how its test in recovery went. A version that is on this Mac shows what its own files hold instead. */")
print("static NSString *const known_apps[][5] = {")
for l in sorted(set(lines)):
    print("    {%s}," % ", ".join('@"%s"' % x for x in (l[1], l[3], l[2], l[4], l[5])))
print("};")
