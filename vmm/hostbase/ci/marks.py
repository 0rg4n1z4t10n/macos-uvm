#!/usr/bin/env python3
"""From process 1's making to the first command, in ms of the guest's clock: marks.py ROWS KIND.... Reads rows.txt (lib.sh) for
starts named hfs-KIND-ROUND. Medians, the last from the VM's start to the first command, then how often each kind was faster than the first in its round."""
import re, statistics, sys

STEPS = ["init", "start", "services", "listen", "now", "command"]
rows = {}
for line in open(sys.argv[1]):
    m = re.match(r"ROW hfs-(.+)-(\d+) +([\d.]+) ([\d.]+)(?: [\d.-]+)? \| guest: (.*)agent (.*)", line)
    if not m or m[1] not in sys.argv[2:]:
        continue
    words = m[5].split()
    at = {words[i]: float(words[i + 1]) for i in range(0, len(words) - 1, 2)}
    words = m[6].split()
    at.update({k: float(v) for k, v in zip(words[2::2], words[3::2])})
    if "process-1" not in at or "now" not in at:
        continue
    at["command"] = at["now"] + float(m[4]) - float(m[3])
    rows.setdefault(int(m[2]), {})[m[1]] = [1000 * (at[s] - at["process-1"]) for s in STEPS] + [1000 * float(m[4])]
print("%-8s" % "", " ".join("%8s" % s for s in STEPS + ["start on"]))
kinds = sys.argv[2:]
for k in kinds:
    got = [r[k] for r in rows.values() if k in r]
    if got:
        both = [r for r in rows.values() if k in r and kinds[0] in r]
        print("%-8s" % k, " ".join("%8.0f" % statistics.median(c) for c in zip(*got)), " %d starts, first command faster than %s in %d of %d" %
              (len(got), kinds[0], sum(r[k][-2] < r[kinds[0]][-2] for r in both), len(both)))
