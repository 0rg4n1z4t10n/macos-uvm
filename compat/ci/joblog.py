#!/usr/bin/env python3
"""joblog.py DIR < job.log: take the files boot.sh put in a job log out of it."""
import base64, os, re, sys

name, data = None, []
for line in sys.stdin.buffer.read().decode("utf-8", "replace").splitlines():
    line = re.sub(r"^\ufeff?\d{4}-\d\d-\d\dT[\d:.]+Z ", "", line)
    if line.startswith("@@FILE "):
        name, data = os.path.basename(line[7:]), []
    elif line == "@@END" and name:
        open(os.path.join(sys.argv[1], name), "wb").write(base64.b64decode("".join(data)))
        print(name)
        name = None
    elif name and line.startswith("@@"):
        data.append(line[2:])
