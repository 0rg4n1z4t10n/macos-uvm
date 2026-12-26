#!/usr/bin/env python3
"""Averages of agenttrial.sh's rows: rows.py FILE NAME... (tags are NAME-1, NAME-2, ...). Seconds from the VMM's start to the
agent's ready line, to the first command's answer, to a network address, to the first name lookup and to the first
answer from a web server, and each name's difference from the first."""
import re, sys

rows = {}
for line in open(sys.argv[1], errors="replace"):
    m = re.match(r"ROW (\S+)-(\d+) +(\S+) +(\S+) +(\S+) +(\S+) +(\S+) \|", line)
    if m:
        rows.setdefault(m.group(1), {})[int(m.group(2))] = [m.group(6), m.group(7), "-", "-", "-"]
    m = re.match(r"NET (\S+)-(\d+) +address (\S+) lookup (\S+) answer (\S+)", line)
    if m and int(m.group(2)) in rows.get(m.group(1), {}):
        rows[m.group(1)][int(m.group(2))][2:] = m.groups()[2:]
base = {}
for name in sys.argv[2:]:
    got = rows.get(name, {})
    for col, what in ((0, "ready"), (1, "first command"), (2, "address"), (3, "name lookup"), (4, "web answer")):
        t = [float(got[n][col]) for n in sorted(got) if got[n][col] != "-"]
        if not t:
            print("%-12s %-13s no boot got there" % (name, what))
            continue
        avg = sum(t) / len(t)
        base.setdefault(what, avg)
        print("%-12s %-13s %s  avg %6.2f  min %6.2f  max %6.2f  %+6.2f  (%d of %d boots)" % (
            name, what, " ".join("%6.2f" % x for x in t), avg, min(t), max(t), avg - base[what], len(t), len(got)))
