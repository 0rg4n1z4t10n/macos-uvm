#!/usr/bin/env python3
"""table.py RESULT.json ...: the results of versions.py as one Markdown table, newest macOS first."""
import json, statistics, sys

CHECKS = ("boot", "command", "files", "layer", "name", "web", "shutdown")
rows = {}
for path in sys.argv[1:]:
    with open(path) as f:
        r = json.load(f)
    if "build" not in r:
        continue
    if r["build"] not in rows or r["when"] > rows[r["build"]]["when"]:
        rows[r["build"]] = r


def middle(r, what):
    t = [b["times"][what] for b in r["boots"] if what in b["times"]]
    return "%.2f s" % statistics.median(t) if t else ""


print("| macOS | Build | Runs | Kernel changes | First command | Web answer | Starts | What failed |\n|---|---|---|---|---|---|---|---|")
for r in sorted(rows.values(), key=lambda r: [int(x) for x in r["version"].split(".")], reverse=True):
    failed = sorted({c for b in r["boots"] for c, x in b["checks"].items() if not x["ok"]}, key=CHECKS.index)
    settings = r.get("settings", "")
    if r.get("runs_without"):
        settings = "all but " + " or ".join(r["runs_without"])
    print("| %s | %s | %s | %s | %s | %s | %d | %s |" % (r["version"], r["build"], "yes" if r["passed"] else "no", settings, middle(r, "command"), middle(r, "web"),
                                                      len(r["boots"]), "base disk: " + r["error"][-150:].replace("\n", " ") if r.get("error") else ", ".join(failed)))
