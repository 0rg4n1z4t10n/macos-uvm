#!/usr/bin/env python3
"""Average length of the stages of a direct boot: steps.py LOGDIR NAME... reads LOGDIR/steps-NAME-N.txt (direct.sh) and, for process 1,
the ROW lines on standard input. The stages of a boot vary less than its total."""
import glob, re, statistics, sys

STAGES = [("memory", None, "pmap_initialized"), ("drivers' lists", "pmap_initialized", "kernelcache_uuid_valid"),
          ("processors", "kernelcache_uuid_valid", "real_ncpus"), ("to BSD", "real_ncpus", "nbuf_headers"),
          ("root disk", "nbuf_headers", "rootvp"), ("mount", "rootvp", "rootvnode")]
marks = {}
for line in sys.stdin:
    row = re.match(r"ROW (\S+) .*?([\d.]+) +([\d.]+) \| guest: exec ([\d.]+) start ([\d.]+)", line)
    if row:
        marks.setdefault(row[1], []).append(tuple(map(float, row.groups()[1:])))
print("%-12s %5s" % ("", "boots"), *("%14s" % name for name, _, _ in STAGES), "%14s" % "process 1", "%14s" % "first command")
for name in sys.argv[2:]:
    boots, starts = [], []
    for path in glob.glob("%s/steps-%s-[0-9]*.txt" % (sys.argv[1], name)):
        at = {}
        for line in open(path):
            if len(line.split()) == 4 and "no symbol" not in line:
                at[line.split()[2]] = float(line.split()[1])
        if "rootvnode" in at and all(end in at for _, _, end in STAGES):
            boots.append([at[end] - at.get(start, 0) for _, start, end in STAGES])
        starts += marks.get(re.search(r"steps-(.*)\.txt", path)[1], [])
    if boots:
        print("%-12s %5d" % (name, len(boots)), *("%14.2f" % statistics.mean(column) for column in zip(*boots)),
              *("%14.2f" % statistics.mean(values) for values in ([s[3] - s[2] for s in starts], [s[1] for s in starts]) if values))
