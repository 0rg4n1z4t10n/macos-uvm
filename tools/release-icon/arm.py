#!/usr/bin/env python3
"""arm.py VERSION[-BUILD] OUT KIND: the recovery system for a survey. Apple silicon's comes out of a whole update as it is, unchecked, so it is for looking only."""
import importlib.util
import json
import pathlib
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent.parent / "apple-index"
if sys.argv[3] == "x86_64":
    sys.exit(subprocess.call([sys.executable, HERE / "fetch.py", sys.argv[1], "recovery", sys.argv[2]]))
spec = importlib.util.spec_from_file_location("fetch", HERE / "fetch.py")
fetch = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fetch)
version, _, build = sys.argv[1].partition("-")
e = next(e for e in json.loads((HERE / "macs.json").read_text())["files"] if e.get("version") == version and build in ("", e.get("build")) and "recovery arm64" in e.get("holds", {}))
print(e["version"], e["build"], *e["holds"]["recovery arm64"])
with open(sys.argv[2], "wb") as to:
    for block in fetch.unpatched(fetch.member(e["address"], *e["holds"]["recovery arm64"][1:])):
        to.write(block)
