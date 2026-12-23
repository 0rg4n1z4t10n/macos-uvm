#!/usr/bin/env python3
"""List and change the launchd jobs of a recoveryOS root.

Usage: launchd-edit.py ROOT REPORT [--disable REGEX]... [--add LABEL=PROGRAM]

launchd on macOS 11+ takes system jobs from the cache System/Library/xpc/launchd.plist,
so jobs are disabled and added there (and an added job is also written to
Library/LaunchDaemons). Every job is listed in REPORT with its program and
whether it was disabled.
"""
import argparse, os, plistlib, re

ap = argparse.ArgumentParser()
ap.add_argument("root")
ap.add_argument("report")
ap.add_argument("--disable", action="append", default=[])
ap.add_argument("--add", action="append", default=[])
a = ap.parse_args()

cache = os.path.join(a.root, "System/Library/xpc/launchd.plist")
pats = [re.compile(p) for p in a.disable]

def program(job):
    return job.get("Program") or " ".join(job.get("ProgramArguments", [])[:3])

def new_job(label, prog):
    return {"Label": label, "ProgramArguments": [prog], "RunAtLoad": True,
            "StandardOutPath": "/dev/console", "StandardErrorPath": "/dev/console",
            "UserName": "root", "POSIXSpawnType": "Interactive"}

rep = open(a.report, "w")
jobs = {}
if os.path.exists(cache):
    with open(cache, "rb") as f:
        cfg = plistlib.load(f)
    for section, entries in cfg.items():
        if not isinstance(entries, dict):
            continue
        for path, job in list(entries.items()):
            if not isinstance(job, dict) or "Label" not in job:
                continue
            prog = program(job)
            off = any(p.search(prog) or p.search(job["Label"]) for p in pats)
            rep.write("%-8s %-13s %-60s %s\n" % ("DISABLED" if off else "", section, job["Label"], prog))
            if off:
                del entries[path]
    if "LaunchDaemons" in cfg:
        for spec in a.add:
            label, prog = spec.split("=", 1)
            cfg["LaunchDaemons"]["/System/Library/LaunchDaemons/%s.plist" % label] = new_job(label, prog)
    with open(cache, "wb") as f:
        plistlib.dump(cfg, f, fmt=plistlib.FMT_BINARY)
else:
    rep.write("no launchd cache at %s\n" % cache)

for d in ("System/Library/LaunchDaemons", "Library/LaunchDaemons"):
    full = os.path.join(a.root, d)
    n = len(os.listdir(full)) if os.path.isdir(full) else -1
    rep.write("%s: %d plists\n" % (d, n))
for spec in a.add:
    label, prog = spec.split("=", 1)
    d = os.path.join(a.root, "Library/LaunchDaemons")
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, label + ".plist"), "wb") as f:
        plistlib.dump(new_job(label, prog), f)
