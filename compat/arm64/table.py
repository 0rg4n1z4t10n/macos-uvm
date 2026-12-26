#!/usr/bin/env python3
"""table.py FACTS: writes versions.tsv, the builds with a kernel for a virtual Mac and what each needs, and prints the ranges for docs/apple-silicon-versions.md."""
import json, pathlib, sys

here = pathlib.Path(__file__).parent
facts = [json.loads(l) for l in open(sys.argv[1])]
number = lambda v: [int(x) for x in v.split(".")]
facts.sort(key=lambda f: (number(f["version"]), len(f["build"]), f["build"]))
with_kernel = [f for f in facts if "parts" in f]
has = lambda f, node, prop=None: node in f["tree"] and (prop is None or prop in f["tree"][node])
COLUMNS = {
    "arguments": lambda f: 608 if number(f["version"])[0] < 14 else 1024,
    "store": lambda f: "chrp" if number(f["version"]) < [12, 3] else "v3",
    "interrupts": lambda f: "messages" if has(f, "arm-io/pcie", "msi-frame-index") else "lines",
    "clock": lambda f: "avp-rtc,pl031-rtc" if has(f, "arm-io/avp-rtc") else "rtc",
    "keys": lambda f: f["places"]["keys"],
    "root": lambda f: int(bool(f["places"]["root"])),
    "storage": lambda f: int(f["places"]["storage"]),
    "halt": lambda f: int(bool(f["places"]["halt"])),
    "nonce_ms": lambda f: f["places"]["wait_ms"],
    "variant": lambda f: int(bool(f["places"]["variant"])),
    "ctrr": lambda f: int(has(f, "arm-io/avp-ctrr")),
    "sealed": lambda f: int(has(f, "arm-io/avp-sealed-registers")),
    "list": lambda f: "shorter" if f["places"].get("list") else "apple",
    "trust": lambda f: f["trust"][0],
    "recovery": lambda f: "encrypted" if f["from"] == "image" and f["parts"]["BaseSystem"][0].endswith(".aea") else "plain",
}
rows = [[f["version"], f["build"], f["from"]] + [str(c(f)) for c in COLUMNS.values()] for f in with_kernel]
with open(here / "versions.tsv", "w") as out:
    out.write("\t".join(["version", "build", "from", *COLUMNS]) + "\n")
    out.writelines("\t".join(r) + "\n" for r in rows)
for i, name in enumerate(COLUMNS, 3):
    runs = []
    for r in rows:
        if not runs or runs[-1][0] != r[i]:
            runs.append([r[i], r[0], r[0]])
        runs[-1][2] = r[0]
    print("%-11s" % name, "; ".join("%s: %s to %s" % tuple(x) for x in runs))
for m in sorted({number(f["version"])[0] for f in facts}):
    a = [f for f in facts if number(f["version"])[0] == m]
    b = [f for f in a if "parts" in f]
    im = [f for f in b if f["from"] == "image"]
    if b:
        print("| %d | %d | %s to %s | %s | %s |" % (m, len(b), im[0]["version"], im[-1]["version"], b[-1]["version"] if b[-1]["from"] == "update" else "",
                                                 ", ".join(f["version"] + " " + f["build"] for f in a if "parts" not in f)))
    else:
        print("| %d | 0 | | | all %d |" % (m, len(a)))
