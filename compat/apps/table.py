#!/usr/bin/env python3
"""table.py RESULTS.jsonl [LIST.jsonl]: the lines of uvm-apps test as a table and as counts; with uvm-apps list also the apps that have no line yet. What an app says in its windows stays out."""
import collections, json, sys

ORDER = ["crashes", "hangs", "the test didn't come back", "doesn't start", "ended by itself", "no window", "draws nothing", "doesn't quit", "runs, sheet open", "no menu", "left out", "not tested", "runs"]


def lines(path):
    return [json.loads(x) for x in open(path) if x.strip()]


def table(results, known=()):
    last = {}
    for r in list(known) + results:
        if r["path"] in last or r in results or r["kind"] == "app":
            last[r["path"]] = r
    rows = sorted(last.values(), key=lambda r: (ORDER.index(r.get("verdict", "not tested")), r["name"]))
    count = collections.Counter(r.get("verdict", "not tested") for r in rows)
    out = [", ".join("%d %s" % (count[v], v) for v in reversed(ORDER) if count[v]), "", "| App | Version | Verdict | Window, ms | Picture, ms | Quit, ms | Seen |", "|---|---|---|---|---|---|---|"]
    for r in rows:
        seen = [r["note"].replace("\n", " ").replace("|", "/")[:120]] if r.get("note") else []
        seen += r.get("reports", [])[:2] + (["windows of " + ", ".join(r["windows of others"])] if r.get("windows of others") else [])
        seen += ["%d %% black" % r["black"]] if r.get("black", 0) > 60 else []
        out.append("| %s | %s | %s | %s | %s | %s | %s |" % (r["name"], r.get("version", ""), r.get("verdict", "not tested"), r.get("ms to window", ""), r.get("ms to picture", ""), r.get("ms to quit", ""), "; ".join(seen)))
    return "\n".join(out)


if __name__ == "__main__":
    print(table(lines(sys.argv[1]), lines(sys.argv[2]) if len(sys.argv) > 2 else ()))
