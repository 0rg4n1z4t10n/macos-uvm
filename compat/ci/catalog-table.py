#!/usr/bin/env python3
"""catalog-table.py UVM_TREE LOG...: puts the ENTRY lines that catalog.py printed into compat/recoveries.json (what is there and
starts keeps its "started") and writes uvm's Sources/UVMCore/RecoveryCatalogTable.swift from it, newest first."""
import datetime, json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
PREFIX = "https://updates.cdn-apple.com/"
path = os.path.join(HERE, "..", "recoveries.json")
with open(path) as f:
    known = json.load(f)
rows = known if isinstance(known, list) else known["recoveries"]
by = {(r["build"], r["sha256"]): r for r in rows}
for log in sys.argv[2:]:
    with open(log, errors="replace") as f:
        for line in f:
            line = re.sub(r"^\d{4}-\S+Z ", "", line)
            if not line.startswith("ENTRY {"):
                continue
            e = json.loads(line[6:])
            if not (re.fullmatch(r"\d+(\.\d+){1,2}", e["version"]) and re.fullmatch(r"\d+[A-Z]\d+[a-z]?", e["build"]) and re.fullmatch(r"[0-9a-f]{64}", e["sha256"])
                    and isinstance(e["size"], int) and re.fullmatch(re.escape(PREFIX) + r"[A-Za-z0-9/._-]+\.zip", e["update"])):
                sys.exit("odd entry in %s: %s" % (log, line[:200]))
            old = by.get((e["build"], e["sha256"]))
            if old:
                old["update"] = e["update"]
            else:
                rows.append(e)
                by[(e["build"], e["sha256"])] = e


def order(r):
    k = re.fullmatch(r"(\d+)([A-Z])(\d+)([a-z]?)", r["build"]).groups()
    return [int(x) for x in (r["version"].split(".") + ["0", "0"])[:3]], int(k[0]), k[1], int(k[2]), k[3]


rows.sort(key=order, reverse=True)
with open(path, "w") as f:
    json.dump(known, f, indent=1)
    f.write("\n")
table = [r for r in rows if r.get("update") or r["version"].startswith("10.")]
builds = [r["build"] for r in table]
twice = sorted({b for b in builds if builds.count(b) > 1})
if twice:
    sys.exit("two files for one build: " + " ".join(twice))
with open(os.path.join(sys.argv[1], "Sources/UVMCore/RecoveryCatalogTable.swift"), "w") as f:
    f.write('extension RecoveryCatalog {\n    /// The day the table was made.\n    public static let listed = "%s"\n\n' % datetime.date.today())
    f.write('    /// Version, build, size and SHA-256 of BaseSystem.dmg, and the whole update\'s path on updates.cdn-apple.com, or \"service\" for the recovery service.\n    static let table = """\n')
    for r in table:
        f.write("        %s %s %d %s %s\n" % (r["version"], r["build"], r["size"], r["sha256"], r["update"][len(PREFIX):] if r.get("update") else "service"))
    f.write('        """\n}\n')
print(len(table), "versions:", " ".join(r["version"] for r in table))
