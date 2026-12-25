#!/usr/bin/env python3
"""Write a layer that brings Apple's jobs for code signing: signing-layer.py ROOT OUT [--keychain] [LABEL...]

ROOT is a mounted system. OUT gets uvm-layer.json and copies of ROOT's job files, so it holds files of Apple's and is not for publishing.
Alone: programs signed by a developer run with the signing driver on, and codesign -v works. --keychain: codesign with a certificate from a
keychain and security work too. LABELs add more jobs."""
import argparse, json, pathlib, plistlib, shutil, sys

VERIFY = ["com.apple.MobileFileIntegrity", "com.apple.trustd", "com.apple.bsd.dirhelper"]
KEYCHAIN = ["com.apple.securityd"]

ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
ap.add_argument("root", type=pathlib.Path)
ap.add_argument("out", type=pathlib.Path)
ap.add_argument("--keychain", action="store_true")
ap.add_argument("labels", nargs="*")
a = ap.parse_args()

jobs = {}
for folder in ("LaunchDaemons", "LaunchDaemons.uvm-disabled"):
    for path in sorted((a.root / "System/Library" / folder).glob("*.plist")):
        jobs.setdefault(plistlib.loads(path.read_bytes()).get("Label"), path)
wanted = list(dict.fromkeys(VERIFY + (KEYCHAIN if a.keychain else []) + a.labels))
missing = [label for label in wanted if label not in jobs]
if missing:
    sys.exit("signing-layer: no job for " + ", ".join(missing))
(a.out / "jobs").mkdir(parents=True, exist_ok=True)
for label in wanted:
    shutil.copyfile(jobs[label], a.out / "jobs" / (label + ".plist"))
(a.out / "uvm-layer.json").write_text(json.dumps({"order": 10, "services": [f"jobs/{label}.plist" for label in wanted]}) + "\n")
print("\n".join(wanted))
