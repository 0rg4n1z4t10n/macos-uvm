#!/usr/bin/env python3
"""before.py LAUNCHD: what launchd runs before its services, from the lists inside it: name, program and conditions."""
import plistlib, sys
from user import Program

p = Program(open(sys.argv[1], "rb").read())
print([(name, size) for name, va, size, *_ in p.sections])
for name, va, size, off, *_ in p.sections:
    b = p.b[off:off + size]
    at = next((i for i in (b.find(b"<?xml"), b.find(b"bplist00")) if 0 <= i < 64), None)
    if at is None or b"root-translation" not in b:
        continue
    d = plistlib.loads(b[at:].split(b"</plist>")[0] + b"</plist>" if b[at:at + 1] == b"<" else b[at:].rstrip(b"\0"))
    print(name, list(d))
    for kind, x in d.items():
        for task, t in x.items() if isinstance(x, dict) else ():
            if isinstance(t, dict) and ("Program" in t or "ProgramArguments" in t):
                print(kind, task, "|", " ".join(map(str, t.get("ProgramArguments", [t.get("Program", "")]))), "|", {k: w for k, w in t.items() if k not in ("ProgramArguments", "Program")})
