#!/usr/bin/env python3
"""recovery.py VERSION[-BUILD] OUT KIND: a recovery system for the survey. KIND: x86_64, arm64 out of a whole update, or restore, Apple silicon's out of a restore image. The last two are unchecked, for looking only."""
import importlib.util
import json
import pathlib
import plistlib
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent.parent / "apple-index"
what, out, kind = sys.argv[1:]
if kind == "x86_64":
    sys.exit(subprocess.call([sys.executable, HERE / "fetch.py", what, "recovery", out]))
spec = importlib.util.spec_from_file_location("fetch", HERE / "fetch.py")
fetch = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fetch)
version, _, build = what.partition("-")
files = [e for e in json.loads((HERE / "macs.json").read_text())["files"] if e.get("version") == version and build in ("", e.get("build")) and e.get("offered")]
if kind == "arm64":
    e = next(e for e in files if "recovery arm64" in e.get("holds", {}))
    blocks = fetch.unpatched(fetch.member(e["address"], *e["holds"]["recovery arm64"][1:]))
else:
    e = next(e for e in files if e["kind"] == "restore")
    names = fetch.index.table(e["address"])
    about = plistlib.loads(b"".join(fetch.member(e["address"], *names["BuildManifest.plist"])))
    path = next(i["Manifest"]["BaseSystem"]["Info"]["Path"] for i in about["BuildIdentities"] if "BaseSystem" in i["Manifest"])
    print(e["version"], e["build"], path, names[path])
    blocks = fetch.member(e["address"], *names[path])
with open(out, "wb") as to:
    for block in blocks:
        to.write(block)
