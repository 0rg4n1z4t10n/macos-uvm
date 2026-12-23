#!/usr/bin/env python3
"""Which launchd services do some binaries name that a recoveryOS root lacks?

Usage: services.py RECOVERY_ROOT NAME=PATH[:PATH...]...
Service names and their jobs come from the running host's launchd plists. A
name found in a binary is only a candidate: it may be on a path never taken.
"""
import collections, os, plistlib, re, sys

root = sys.argv[1]


def jobs(base):
    found = {}
    cache = os.path.join(base, "System/Library/xpc/launchd.plist")
    sources = []
    if os.path.exists(cache):
        with open(cache, "rb") as f:
            for section, entries in plistlib.load(f).items():
                if isinstance(entries, dict):
                    sources += [(section, j) for j in entries.values() if isinstance(j, dict) and "Label" in j]
    for section in ("LaunchDaemons", "LaunchAgents"):
        for lib in ("System/Library", "Library"):
            d = os.path.join(base, lib, section)
            for n in os.listdir(d) if os.path.isdir(d) else []:
                try:
                    with open(os.path.join(d, n), "rb") as f:
                        sources.append((section, plistlib.load(f)))
                except Exception:
                    pass
    for section, job in sources:
        prog = job.get("Program") or (job.get("ProgramArguments") or [""])[0]
        for name in list(job.get("MachServices", {})) + [job.get("Label", "")]:
            found.setdefault(name, (section, job.get("Label", ""), prog))
    return found


host, rec = jobs("/"), jobs(root)
print("services and jobs: host %d, recovery %d" % (len(host), len(rec)))
token = re.compile(rb"com\.apple\.[A-Za-z0-9_.\-]{3,100}")
for spec in sys.argv[2:]:
    group, paths = spec.split("=", 1)
    used = collections.defaultdict(set)
    for top in paths.split(":"):
        names = [top] if os.path.isfile(top) else [os.path.join(d, n) for d, _, ns in os.walk(top) for n in ns]
        for p in names:
            if os.path.islink(p) or not os.path.isfile(p):
                continue
            with open(p, "rb") as f:
                if f.read(4) not in (b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe"):
                    continue
                f.seek(0)
                for t in set(token.findall(f.read())):
                    if t.decode() in host:
                        used[t.decode()].add(os.path.basename(p))
    lack = {n: by for n, by in used.items() if n not in rec}
    print("== %s names %d services, %d not in recovery" % (group, len(used), len(lack)))
    for n, by in sorted(lack.items()):
        section, label, prog = host[n]
        there = "program in recovery" if prog and os.path.exists(root + prog) else "no program in recovery"
        print("%-55s %-13s %-22s %s  <- %s" % (n, section, there, prog, ", ".join(sorted(by)[:3])))
