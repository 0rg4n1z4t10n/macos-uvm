#!/usr/bin/env python3
"""boottasks.py LAUNCHD: the tasks that launchd runs before its services, as its own list has them: name, program and conditions."""
import plistlib, sys
from user import Program

p = Program(open(sys.argv[1], "rb").read())
for name, va, size, off, *_ in p.sections:
    if name == "__bs_plist":
        d = plistlib.loads(p.b[off:off + size].rstrip(b"\0"))
        for task, x in d.items():
            print(task, "|", " ".join(map(str, x.get("ProgramArguments", [x.get("Program", "")]))) if isinstance(x, dict) else x, "|", {k: v for k, v in x.items() if k not in ("ProgramArguments", "Program")} if isinstance(x, dict) else "")
