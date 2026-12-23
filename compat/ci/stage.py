#!/usr/bin/env python3
"""stage.py SERIAL.log VERSION HV VARIANT GUI WHY NET: one result line for a boot."""
import json, os, re, sys

log, ver, hv, var, gui, why, net = sys.argv[1:8]
STAGES = [("opencore", r"OCB?: |OpenCore|BS: "), ("booter", r"#\[EB|EB\||boot\.efi|\[EB"),
          ("kernel", r"Darwin Kernel Version"), ("cpus", r"Started cpu|AP on-line|cpu.*started|ACPI_SMC_PlatformPlugin|AppleACPICPU"),
          ("root", r"BSD root|root device|mounted root|Got boot device"),
          ("launchd", r"launchd|com\.apple\.xpc|Early boot|Running fsck|Single-user|systemkeychain|kextd"),
          ("windowserver", r"WindowServer|loginwindow|CoreGraphics|IOHIDSystem.*open|Language Chooser")]
seen, panic, darwin = {}, "", ""
for raw in open(log, errors="replace") if os.path.exists(log) else []:
    m = re.match(r"\s*([0-9.]+) (.*)", raw)
    if not m:
        continue
    t, s = float(m.group(1)), m.group(2)
    for name, rx in STAGES:
        if name not in seen and re.search(rx, s):
            seen[name] = t
    if not darwin and "Darwin Kernel Version" in s:
        darwin = re.search(r"Darwin Kernel Version ([0-9.]+)", s).group(1)
    if not panic and re.search(r"panic\(", s):
        panic = s[:240]
last = ("first-program" if "ran our first program" in why else "gui") if gui else next((n for n, _ in reversed(STAGES) if n in seen), "nothing")
print("RESULT " + json.dumps({"version": ver, "hv": hv, "variant": var, "reached": last, "why": why,
                              "darwin": darwin, "times": seen, "gui": gui or None, "panic": panic, "net": net[:160]}))
