#!/usr/bin/env python3
"""Print boot milestones from a timestamped serial log written by ts.py."""
import re, sys

MARKS = [
    ("first serial output", r"."),
    ("OpenCore", r"OC:|OpenCore|OCB:|BS: "),
    ("kernel banner", r"Darwin Kernel Version"),
    ("ACPI/platform up", r"ACPI: |AppleACPICPU"),
    ("BSD init", r"bsd_init|BSD root"),
    ("root mounted", r"BSD root: .*major|apfs_vfsop_mount|mounted root"),
    ("launchd", r"launchd|com\.apple\.xpc\.launchd"),
    ("uvm init", r"UVM-INIT pid"),
    ("uvm init done", r"UVM-INIT done"),
    ("agent hello", r"UVM-AGENT-READY"),
    ("panic", r"panic\(|Kernel trap"),
]

lines = []
for raw in open(sys.argv[1], errors="replace"):
    parts = re.sub(r"\x1b\[[0-9;]*[A-Za-z]", "", raw.strip()).split(" ", 1)
    try:
        lines.append((float(parts[0]), parts[1] if len(parts) > 1 else ""))
    except ValueError:
        pass
for name, rx in MARKS:
    r = re.compile(rx)
    hit = next(((t, s) for t, s in lines if s.strip() and r.search(s)), None)
    print("%-22s %s" % (name, "%7.3f s  %s" % (hit[0], hit[1][:90]) if hit else "-"))
print("%-22s %s" % ("serial lines", len(lines)))
