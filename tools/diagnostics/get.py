#!/usr/bin/env python3
"""get.py FOLDER [BOARD | ADDRESS of an AppleDiagnostics.dmg]: Apple Diagnostics from Apple's recovery service or catalog, checked by Apple's signature and unpacked: FOLDER/System/Library/CoreServices/.diagnostics."""
import importlib.util
import pathlib
import shutil
import subprocess
import sys

spec = importlib.util.spec_from_file_location("index", pathlib.Path(__file__).resolve().parents[1] / "apple-index/apple-index.py")
index = importlib.util.module_from_spec(spec)
spec.loader.exec_module(index)

to, what = pathlib.Path(sys.argv[1]), sys.argv[2] if len(sys.argv) > 2 else "Mac-AA95B1DDAB278B95"
if what.startswith("http"):
    e = {"address": what, "pieces": what.rsplit(".", 1)[0] + ".chunklist"}
else:
    told = index.service("Diagnostics", *what.split(","))
    if not told:
        sys.exit("get.py: Apple has no Diagnostics for " + what)
    e = {"address": told["AU"], "pieces": told["CU"], "told": told}
to.mkdir(parents=True)
image = index.fetch(e, to)
subprocess.run(["7z", "x", "-y", "-o" + str(to / "all"), str(image)], check=True, stdout=subprocess.DEVNULL)
found = next((to / "all").rglob(".diagnostics"), None)
if not found:
    print("\n".join(str(p.relative_to(to / "all")) for p in (to / "all").rglob("*") if p.is_file())[:6000])
    sys.exit("get.py: no .diagnostics in the image")
(to / "System/Library/CoreServices").mkdir(parents=True)
shutil.move(found, to / "System/Library/CoreServices/.diagnostics")
shutil.rmtree(to / "all")
image.unlink()
