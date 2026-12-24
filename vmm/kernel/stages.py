#!/usr/bin/env python3
"""Compare boots stage by stage: stages.py LOG [LOG ...] [-- LOG ...]
The logs are trial.sh's serial logs. Everything after -- is the second group. Prints seconds between the
marks, each group's average and the difference."""
import re
import sys

MARKS = [("kernel's first line", r"Darwin Kernel Version"), ("page structs", r"init/release time"),
         ("pmap tables", r"vm_compressor_mode"), ("IPC tables", r"mig_table_max"),
         ("BSD starts", r"Copyright \(c\) 1982"), ("buffer headers", r"buffer headers"),
         ("network stack", r"dlil_init"), ("root device", r"Got boot device"),
         ("hand-over to process 1", r"load_init_program"), ("libignition", r"ignite\(\) returned"),
         ("dyld", r"dyld: simulator status"), ("our first line", r"UVM-PID1 up"), ("shell", r"UVM-SHELL ready")]


def times(path):
    got = {}
    for line in open(path, errors="replace"):
        p = line.strip().split(" ", 1)
        try:
            t = float(p[0])
        except ValueError:
            continue
        for name, rx in MARKS:
            if name not in got and len(p) > 1 and re.search(rx, p[1]):
                got[name] = t
    return got


args = sys.argv[1:]
cut = args.index("--") if "--" in args else len(args)
groups = [g for g in ([(p, times(p)) for p in args[:cut]], [(p, times(p)) for p in args[cut + 1:]]) if g]
for g in groups:
    for p, t in list(g):
        if "shell" not in t:
            print("left out, no shell: %s" % p)
            g.remove((p, t))
mean = lambda v: sum(v) / len(v) if v else float("nan")


def row(label, a, b):
    cells = [[t[b] - t[a] for _, t in g if a in t and b in t] for g in groups]
    text = "%-24s" % label + "  |".join("".join("%7.2f" % x for x in c) + "  avg %6.2f" % mean(c) for c in cells)
    if len(cells) == 2:
        text += "  diff %+6.2f" % (mean(cells[1]) - mean(cells[0]))
    print(text)


for (a, _), (b, _) in zip(MARKS, MARKS[1:]):
    row(b, a, b)
row("total to process 1", MARKS[0][0], "hand-over to process 1")
row("total to the shell", MARKS[0][0], "shell")
