#!/usr/bin/env python3
"""merge.py FOLDER OUT.json [RESULTS]: catalogue.py's lists of single versions (FOLDER/VERSION.json) as one list, newest first, with what a test VM can't give and how far each app is tested. Prints the counts and the table of
docs/apps/bundled.md. Without FOLDER/VERSION.json the entries of a version stay as OUT.json has them. RESULTS holds uvm-apps' lines as VERSION-full.jsonl, VERSION-recovery.jsonl, "VERSION-recovery start.jsonl" (the full system on Recovery's start) and, for the jobs, VERSION-full-do.jsonl."""
import json, pathlib, re, sys

# What the main job of an app needs and a test VM hasn't: by hand, since a right in a program says only what it may use.
NEEDS = {
    "Apple Account": ["App Store", "FaceTime", "FindMy", "Messages", "Home", "Phone", "PeopleMessageService", "FamilyExtensionHost"],
    "camera": ["Photo Booth", "FaceTime", "Desk View"], "microphone": ["VoiceMemos", "FaceTime"],
    "iPhone": ["iPhone Mirroring", "Phone", "Desk View"], "Bluetooth": ["Bluetooth File Exchange", "BluetoothSetupAssistant", "Paired Devices"],
    "Wi-Fi card": ["Wireless Diagnostics", "AirPort Utility"], "DVD drive": ["DVD Player"], "an Intel Mac": ["Boot Camp Assistant", "Expansion Slot Utility"],
    "Apple's own display": ["Pro Display Calibrator", "Medical Imaging Calibrator"], "Apple Intelligence": ["Image Playground"], "an account with a mail service": ["Mail"], "AVB network card": ["AVB Configuration", "AVB Audio Configuration"],
}
# Apps whose first pass a person has looked at (picture and words), where the program's verdict says less than what was seen.
SEEN = {"27.3.1": {
    "FaceTime": ("opens, rest not testable", "shows its sign-in window and waits"), "Phone": ("opens, rest not testable", "shows FaceTime's sign-in window and waits"),
    "Keychain Access": ("opens", "asks first whether to open Passwords instead"), "Expansion Slot Utility": ("opens, rest not testable", "says that it isn't meant for this Mac"),
    "Desk View": ("opens, rest not testable", "says that no camera is connected; few colors, but drawn"), "AddPrinter": ("opens", "drawn right; its menus are off while the window waits"),
    "Apple Diagnostics": ("opens, rest not testable", "tries to reach Apple's support"),
}}
folder = pathlib.Path(sys.argv[1]); out = []


def last(name):
    f = pathlib.Path(sys.argv[3], name + ".jsonl") if len(sys.argv) > 3 else None
    return {r["path"]: "runs" if r.get("verdict") == "runs, sheet open" or (r.get("verdict") == "doesn't quit" and "AXSheet" in r.get("kinds", {})) else r.get("verdict", "") for r in map(json.loads, open(f))} if f and f.exists() else {}


def state(path, kind, opens, does, exists, cannot):
    """not there, not tested, helper: ... (no window is asked of a program that isn't an app), fails, opens (its job unchecked), opens, rest not testable, works"""
    said = opens.get(path, "left out")
    if said == "no window" and does.get(path) == "does its job": return "works" # it opens a window only with a document
    if kind != "app" and said in ("no window", "ended by itself"): return "helper: " + said
    if said not in ("runs", "left out"): return "fails: " + said
    if said == "left out": return "not tested" if exists else "not there"
    if does.get(path) == "does its job": return "works"
    if does.get(path) == "not testable" or (cannot and path not in does): return "opens, rest not testable"
    return "opens" if path not in does or does[path] in ("not checked", "no network") else "fails: " + does[path]


for f in sorted(folder.glob("*.json"), key=lambda f: [-int(x) for x in f.stem.split(".")]):
    d = json.load(open(f)); rec = {a["id"] for a in d["recovery"]}
    seen = {w: (last(d["version"] + "-" + w), last(d["version"] + "-" + w + "-do")) for w in ("full", "recovery", "recovery start")}
    for where in ("full", "recovery"):
        for a in d[where]:
            if where == "recovery" and any(b["id"] == a["id"] and b["path"] == a["path"] for b in d["full"]): continue
            e = {k: a[k] for k in ("name", "path", "id", "version", "build", "kind")}
            e.update(macos=d["version"], system="both" if where == "full" and a["id"] in rec else where)
            by_hand = SEEN.get(d["version"], {}).get(a["name"])
            if by_hand and a["path"] in seen["full"][0]: seen["full"][0][a["path"]] = "runs"
            cannot = any(a["name"] in v for v in NEEDS.values())
            e["state"] = {w: state(a["path"], a["kind"], *seen[w], e["system"] in ("both", w), cannot) for w in ("full", "recovery")}
            opens, does = seen["recovery start"]; at = a["path"]
            if at in opens or at in does:
                e["state"]["recovery start"] = "works" if does.get(at) == "does its job" else state(at, a["kind"], {at: opens.get(at, "runs")}, does, True, cannot)
            if by_hand:
                e["seen"] = by_hand[1]
                if e["state"]["full"] == "opens": e["state"]["full"] = by_hand[0]
            if "recovery lacks" in a: e["recovery lacks"] = [re.sub(r"^/System/Library/|\.framework/.*$", "", x) for x in a.get("recovery lacks", [])]
            if a.get("services recovery lacks"): e["services recovery lacks"] = a["services recovery lacks"]
            n = [k for k, v in NEEDS.items() if a["name"] in v]
            if n: e["test VM lacks"] = n
            may = [k for k in ("camera", "microphone", "audio-input", "bluetooth") if any(k in r for r in a["rights"])]
            if may: e["may use"] = may
            out.append(e)
    if not d["full"]:
        print("| %s | not read | not read | %d | open | open |" % (d["version"], sum(a["kind"] == "app" for a in d["recovery"])))
        continue
    full = [a for a in d["full"] if a["kind"] == "app"]
    lacks = [len(a.get("recovery lacks", [])) for a in full]
    print("| %s | %d | %d | %d | %s | %s |" % (d["version"], len(full), sum(a["kind"] != "app" for a in d["full"]), sum(a["kind"] == "app" for a in d["recovery"]), sum(x <= 2 for x in lacks) if d["recovery"] and any("recovery lacks" in a for a in full) else "open", sum(bool([k for k, v in NEEDS.items() if a["name"] in v]) for a in full)))
old = pathlib.Path(sys.argv[2])
if old.exists():
    new = {e["macos"] for e in out}; out += [e for e in json.load(open(old)) if e["macos"] not in new]
out.sort(key=lambda e: [-int(x) for x in e["macos"].split(".")])
json.dump(out, open(sys.argv[2], "w"), indent=0, ensure_ascii=False)
