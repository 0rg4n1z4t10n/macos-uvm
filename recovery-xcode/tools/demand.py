#!/usr/bin/env python3
"""demand.py ROOT: change launchd's jobs in ROOT (made by vmm/recovery/jobs.sh) so that none of Apple's
starts by itself, only when a program asks for its service. What runs after a test is then what the test needs.
Jobs that nobody can ask for are taken out. Ours (com.github.uvm.*) stay as they are."""
import os, plistlib, sys

ASKED = ("MachServices", "Sockets", "LaunchEvents", "XPCService")


def change(job):
    """Whether the job stays."""
    if job.get("Label", "").startswith("com.github.uvm."):
        return True
    for key in ("RunAtLoad", "KeepAlive", "StartInterval", "StartCalendarInterval", "LaunchEvents"):
        job.pop(key, None)
    return any(job.get(k) for k in ASKED)


root = sys.argv[1]
gone = kept = 0
for folder in ("LaunchDaemons", "LaunchAgents"):
    d = os.path.join(root, "System/Library", folder)
    for name in sorted(os.listdir(d)) if os.path.isdir(d) else []:
        path = os.path.join(d, name)
        try:
            with open(path, "rb") as f:
                job = plistlib.load(f)
        except Exception as e:
            print("%s: %s" % (name, e))
            continue
        if change(job):
            kept += 1
            with open(path, "wb") as f:
                plistlib.dump(job, f)
        else:
            gone += 1
            os.remove(path)
cache = os.path.join(root, "System/Library/xpc/launchd.plist")
with open(cache, "rb") as f:
    cfg = plistlib.load(f)
for section, jobs in cfg.items():
    if section in ("LaunchDaemons", "LaunchAgents"):
        cfg[section] = {p: j for p, j in jobs.items() if change(j)}
with open(cache, "wb") as f:
    plistlib.dump(cfg, f, fmt=plistlib.FMT_BINARY)
print("demand: %d jobs wait to be asked, %d taken out" % (kept, gone))
