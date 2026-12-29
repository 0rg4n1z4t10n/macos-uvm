#!/usr/bin/env python3
"""apps.py BUNDLED.JSON VERSION=LIST.jsonl.. > app/apps-known.h: the apps with a window that each version holds, by the catalogue that was read from Apple's own images (docs/apps), and by lists that `uvm-apps list` made in a full system."""
import json, sys

places = {"/System/Installation/CDIS/": "own screen", "/System/Library/CoreServices/": "part"}
lines = []
apps = json.load(open(sys.argv[1]))
for a in sys.argv[2:]:
    version, path = a.split("=")
    apps += [dict(json.loads(l), macos=version, system="full", state={"full": "not tested"}) for l in open(path)]
for a in apps:
    if a["kind"] != "app" or a["system"] == "full":
        continue
    kind = next((k for p, k in places.items() if a["path"].startswith(p) and "/" not in a["path"][len(p):]), "app")
    lines.append((-float(a["macos"].split(".")[0]), a["macos"], a["name"], kind, a["path"], a["state"]["recovery"]))
print("/* Made by rig/apps.py from docs/apps/bundled.json. Version, kind, name, place, and how its test in recovery went. A version that is on this Mac shows what its own files hold instead. */")
print("static NSString *const known_apps[][5] = {")
for l in sorted(set(lines)):
    print("    {%s}," % ", ".join('@"%s"' % x for x in (l[1], l[3], l[2], l[4], l[5])))
print("};")
print("/* The same of the full systems: version, name, place, state. */")
print("static NSString *const known_full[][4] = {")
for a in sorted(apps, key=lambda a: (-float(a["macos"].split(".")[0]), a["name"].lower())):
    if a["kind"] == "app" and a["system"] != "recovery":
        print("    {%s}," % ", ".join('@"%s"' % x for x in (a["macos"], a["name"], a["path"], a["state"]["full"])))
print("};")
