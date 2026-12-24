#!/usr/bin/env python3
"""Stages of the starts in LOGDIR that took turns: pairs.py LOGDIR FIRST SECOND. Seconds, medians, and how often SECOND was
faster in its round. Reads rows.txt and steps-NAME-ROUND.txt (hostbase/ci/lib.sh)."""
import glob, re, statistics, sys

ORDER = ["pmap_initialized", "kernelcache_uuid_valid", "real_ncpus", "nbuf_headers", "rootvp", "rootvnode"]
STAGES = ["memory", "drivers' lists", "processors", "to BSD", "root disk", "mount", "to the agent", "first command", "disk to root", "in all"]
logs, first, second = sys.argv[1:]
rows = {}
for line in open(logs + "/rows.txt"):
    row = re.match(r"ROW (\S+) +([\d.]+) ([\d.]+)(?: [\d.-]+)? \|", line)
    if row:
        rows[row[1]] = float(row[2]), float(row[3])
starts = {}
for name in (first, second):
    for path in glob.glob("%s/steps-%s-[0-9]*.txt" % (logs, name)):
        tag = re.search(r"steps-(.*)\.txt", path)[1]
        at = {}
        for line in open(path):
            part = line.split()
            if len(part) == 4 and part[1][0].isdigit():
                at[part[2]] = float(part[1])
        if tag in rows and all(step in at for step in ORDER):
            t = [0] + [at[step] for step in ORDER] + list(rows[tag])
            starts.setdefault(int(tag.rsplit("-", 1)[1]), {})[name] = [b - a for a, b in zip(t, t[1:])] + [t[6] - t[4], t[8]]
rounds = [r for r in starts.values() if len(r) == 2]
if rounds:
    print("%-15s %7s %7s %7s  %s" % ("%d rounds" % len(rounds), first, second, "less", "faster in"))
    for i, stage in enumerate(STAGES):
        a, b = ([r[name][i] for r in rounds] for name in (first, second))
        less = statistics.median(x - y for x, y in zip(a, b))
        print("%-15s %7.2f %7.2f %7.2f  %d of %d" % (stage, statistics.median(a), statistics.median(b), less, sum(y < x for x, y in zip(a, b)), len(a)))
