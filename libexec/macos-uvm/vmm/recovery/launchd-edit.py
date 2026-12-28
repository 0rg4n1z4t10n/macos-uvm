#!/usr/bin/env python3
"""List and change the launchd jobs of a recoveryOS root.

Usage: launchd-edit.py ROOT REPORT [--disable REGEX]... [--keep REGEX] [--add LABEL=PROGRAM] [--add-plist FILE]

launchd on macOS 11+ takes system jobs from the cache System/Library/xpc/launchd.plist,
so jobs are disabled and added there. --keep disables all whose label doesn't match. Every job is listed in REPORT with its program and
whether it was disabled.
"""
import argparse, os, plistlib, re

ap = argparse.ArgumentParser()
ap.add_argument("root")
ap.add_argument("report")
ap.add_argument("--disable", action="append", default=[])
ap.add_argument("--keep", type=re.compile)
ap.add_argument("--add", action="append", default=[])
ap.add_argument("--add-plist", action="append", default=[])
a = ap.parse_args()

cache = os.path.join(a.root, "System/Library/xpc/launchd.plist")
pats = [re.compile(p) for p in a.disable]

def program(job):
    return job.get("Program") or " ".join(job.get("ProgramArguments", [])[:3])

def disabled(job):
    prog, label = program(job), job.get("Label", "")
    return a.keep and not a.keep.search(label) or any(p.search(prog) or p.search(label) for p in pats)

def new_job(label, prog):
    return {"Label": label, "ProgramArguments": [prog], "RunAtLoad": True,
            "StandardOutPath": "/dev/console", "StandardErrorPath": "/dev/console",
            "UserName": "root", "POSIXSpawnType": "Interactive"}

added = {}
for spec in a.add:
    label, prog = spec.split("=", 1)
    added[label] = new_job(label, prog)
for path in a.add_plist:
    with open(path, "rb") as f:
        job = plistlib.load(f)
    added[job["Label"]] = job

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
            prog, off = program(job), disabled(job)
            rep.write("%-8s %-13s %-60s %s\n" % ("DISABLED" if off else "", section, job["Label"], prog))
            if off:
                del entries[path]
    if "LaunchDaemons" in cfg:
        for label, job in added.items():
            cfg["LaunchDaemons"]["/System/Library/LaunchDaemons/%s.plist" % label] = job
    with open(cache, "wb") as f:
        plistlib.dump(cfg, f, fmt=plistlib.FMT_BINARY)
else:
    rep.write("no launchd cache at %s\n" % cache)

# launchd in recoveryOS also bootstraps the plists themselves, so change both.
for d in ("System/Library/LaunchDaemons", "System/Library/LaunchAgents"):
    full = os.path.join(a.root, d)
    if not os.path.isdir(full):
        continue
    off_dir = full + ".uvm-disabled"
    os.makedirs(off_dir, exist_ok=True)
    for name in sorted(os.listdir(full)):
        try:
            with open(os.path.join(full, name), "rb") as f:
                job = plistlib.load(f)
        except Exception:
            continue
        if disabled(job):
            rep.write("DISABLED %-13s %-60s %s\n" % (d.split("/")[-1] + "/", job.get("Label"), program(job)))
            os.rename(os.path.join(full, name), os.path.join(off_dir, name))
    rep.write("%s: %d plists left\n" % (d, len(os.listdir(full))))
for label, job in added.items():
    with open(os.path.join(a.root, "System/Library/LaunchDaemons", label + ".plist"), "wb") as f:
        plistlib.dump(job, f)
