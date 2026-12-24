#!/usr/bin/env python3
"""Starts compared without the host's own ups and downs: hostspeed.py ROWS LOGS KIND.... Until "kernproc" (LOGS/vmm-NAME.err) the
kernel hasn't read the disk yet, so an image or the guest's programs can't change that time; where it's long, the Mac was slow.
Medians of it, of the time from the root volume to the first command, and of that time divided by the first."""
import re, statistics, sys

rows = {}
for line in open(sys.argv[1]):
    m = re.match(r"ROW (hfs-(.+)-(\d+)) +([\d.]+) ([\d.]+)", line)
    if not m or m[2] not in sys.argv[3:]:
        continue
    at = {w[2]: float(w[1]) for w in map(str.split, open("%s/vmm-%s.err" % (sys.argv[2], m[1]), errors="replace")) if len(w) > 2 and w[0] == "watch"}
    if "kernproc" in at and "rootvnode" in at:
        rows.setdefault(m[2], []).append((at["kernproc"], float(m[5]) - at["rootvnode"], (float(m[5]) - at["rootvnode"]) / at["kernproc"]))
print("%-8s %9s %9s %9s" % ("", "kernproc", "root-cmd", "per speed"))
for k in sys.argv[3:]:
    if k in rows:
        print("%-8s %9.2f %9.2f %9.2f  %d starts" % (k, *[statistics.median(c) for c in zip(*rows[k])], len(rows[k])))
