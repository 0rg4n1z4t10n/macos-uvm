#!/usr/bin/env python3
"""Change the launchd jobs of a recoveryOS root (its cache xpc/launchd.plist).

Usage: launchjobs.py ROOT [--disable REGEX]... [--keep REGEX] [--jobs DIR] [--add LABEL=PROGRAM]...
Prints every job: state, section, label, program. The job files themselves get
the same changes: launchd falls back to them when folders the cache describes
(SystemLibraryTreeState) have changed, as they have once frameworks are added.
"""
import argparse, os, plistlib, re

ap = argparse.ArgumentParser()
ap.add_argument("root")
ap.add_argument("--disable", action="append", default=[])
ap.add_argument("--disable-file", help="more regular expressions, one a line")
ap.add_argument("--keep")
ap.add_argument("--jobs")
ap.add_argument("--add", action="append", default=[])
a = ap.parse_args()
if a.disable_file:
    with open(a.disable_file) as f:
        a.disable += [l.strip() for l in f if l.strip()]
cache = os.path.join(a.root, "System/Library/xpc/launchd.plist")
with open(cache, "rb") as f:
    cfg = plistlib.load(f)


def program(job):
    return job.get("Program") or " ".join(job.get("ProgramArguments", [])[:3])


def unwanted(job):
    text = job["Label"] + " " + program(job)
    return any(re.search(p, text) for p in a.disable) and not (a.keep and re.search(a.keep, text))


def write(folder, job):
    with open(os.path.join(a.root, "System/Library", folder, job["Label"] + ".plist"), "wb") as f:
        plistlib.dump(job, f)


for folder in ("LaunchDaemons", "LaunchAgents"):
    d = os.path.join(a.root, "System/Library", folder)
    names = sorted(os.listdir(d)) if os.path.isdir(d) else []
    gone = 0
    for n in names:
        path = os.path.join(d, n)
        try:
            with open(path, "rb") as f:
                job = plistlib.load(f)
        except Exception:
            continue
        if "Label" in job and unwanted(job):
            os.remove(path)
            gone += 1
    print("%s: %d files, %d removed" % (folder, len(names), gone))
print("sections:", {k: len(v) for k, v in cfg.items() if isinstance(v, dict)})
for section, entries in cfg.items():
    if not isinstance(entries, dict):
        continue
    for path, job in list(entries.items()):
        if not isinstance(job, dict) or "Label" not in job:
            continue
        off = unwanted(job)
        print("%-4s %-13s %-60s %s" % ("off" if off else "", section, job["Label"], program(job)))
        if off:
            del entries[path]
if a.jobs:
    for name in sorted(os.listdir(a.jobs)):
        with open(os.path.join(a.jobs, name), "rb") as f:
            job = plistlib.load(f)
        section = "LaunchAgents" if name.startswith("agent.") else "LaunchDaemons"
        cfg.setdefault(section, {})["/System/Library/%s/%s.plist" % (section, job["Label"])] = job
        write(section, job)
        print("%-4s %-13s %-60s %s" % ("new", section, job["Label"], program(job)))
for spec in a.add:
    label, prog = spec.split("=", 1)
    job = {"Label": label, "ProgramArguments": [prog], "RunAtLoad": True, "UserName": "root",
           "StandardOutPath": "/dev/console", "StandardErrorPath": "/dev/console", "POSIXSpawnType": "Interactive"}
    cfg["LaunchDaemons"]["/System/Library/LaunchDaemons/%s.plist" % label] = job
    write("LaunchDaemons", job)
    print("%-4s %-13s %-60s %s" % ("new", "LaunchDaemons", label, prog))
with open(cache, "wb") as f:
    plistlib.dump(cfg, f, fmt=plistlib.FMT_BINARY)
