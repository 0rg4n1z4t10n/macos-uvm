#!/usr/bin/env python3
"""merge.py FOLDER OUT.json: catalogue.py's lists of single versions (FOLDER/VERSION.json) as one list, newest first, with what a test VM can't give. Prints the counts and the table of docs/apps/bundled.md."""
import json, pathlib, re, sys

# What the main job of an app needs and a test VM hasn't: by hand, since a right in a program says only what it may use.
NEEDS = {
    "Apple Account": ["App Store", "FaceTime", "FindMy", "Messages", "Home", "Phone", "PeopleMessageService", "FamilyExtensionHost"],
    "camera": ["Photo Booth", "FaceTime", "Desk View"], "microphone": ["VoiceMemos", "FaceTime"],
    "iPhone": ["iPhone Mirroring", "Phone", "Desk View"], "Bluetooth": ["Bluetooth File Exchange", "BluetoothSetupAssistant", "Paired Devices"],
    "Wi-Fi card": ["Wireless Diagnostics", "AirPort Utility"], "DVD drive": ["DVD Player"], "an Intel Mac": ["Boot Camp Assistant", "Expansion Slot Utility"],
    "Apple's own display": ["Pro Display Calibrator", "Medical Imaging Calibrator"], "Apple Intelligence": ["Image Playground"], "an account with a mail service": ["Mail"], "AVB network card": ["AVB Configuration", "AVB Audio Configuration"],
}
folder = pathlib.Path(sys.argv[1]); out = []
for f in sorted(folder.glob("*.json"), key=lambda f: [-int(x) for x in f.stem.split(".")]):
    d = json.load(open(f)); rec = {a["id"] for a in d["recovery"]}
    for where in ("full", "recovery"):
        for a in d[where]:
            if where == "recovery" and any(b["id"] == a["id"] and b["path"] == a["path"] for b in d["full"]): continue
            e = {k: a[k] for k in ("name", "path", "id", "version", "build", "kind")}
            e.update(macos=d["version"], system="both" if where == "full" and a["id"] in rec else where)
            if d["recovery"] and where == "full": e["recovery lacks"] = [re.sub(r"^/System/Library/|\.framework/.*$", "", x) for x in a.get("recovery lacks", [])]
            if a.get("services recovery lacks"): e["services recovery lacks"] = a["services recovery lacks"]
            n = [k for k, v in NEEDS.items() if a["name"] in v]
            if n: e["test VM lacks"] = n
            may = [k for k in ("camera", "microphone", "audio-input", "bluetooth") if any(k in r for r in a["rights"])]
            if may: e["may use"] = may
            out.append(e)
    full = [a for a in d["full"] if a["kind"] == "app"]
    lacks = [len(a.get("recovery lacks", [])) for a in full]
    print("| %s | %d | %d | %d | %s | %s |" % (d["version"], len(full), sum(a["kind"] != "app" for a in d["full"]), sum(a["kind"] == "app" for a in d["recovery"]), sum(x <= 2 for x in lacks) if d["recovery"] else "open", sum(bool([k for k, v in NEEDS.items() if a["name"] in v]) for a in full)))
json.dump(out, open(sys.argv[2], "w"), indent=0, ensure_ascii=False)
