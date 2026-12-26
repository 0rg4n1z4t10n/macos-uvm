#!/usr/bin/env python3
"""In agenttrial.sh's place for test.sh: a line of the same form, with model.py's time."""
import os, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import model

tag, *rest = sys.argv[1:]
t = model.firmware(open("vm/uvmrec.cdr").read().strip(), dict(r.split("=", 1) for r in rest)) / 10
print("ROW tag                fw kernel  load1  ready    cmd")
print("ROW %-14s   1.00   2.00      - %6.2f %6.2f | guest: services 1.1 net 1.5 | %s" % (tag, t, t + 0.01, " ".join(rest)))
