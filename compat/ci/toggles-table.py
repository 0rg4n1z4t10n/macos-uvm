#!/usr/bin/env python3
"""toggles-table.py [--check]: compat/toggles/toggles.tsv and the tables of docs/version-toggles.md, from toggles.json (what each change is), results.jsonl (where it finds its
place: toggles-check.py's RESULT lines, one per build) and compat/results (what ran on Macs). --check only says whether they are up to date."""
import json, os, re, sys

here = os.path.dirname(os.path.abspath(__file__)) + "/.."
number = lambda v: [int(x) for x in v.split(".")]
major = lambda v: ".".join(v.split(".")[:2]) if v.startswith("10.") else v.split(".")[0]
builds = sorted((json.loads(l) for l in open(here + "/toggles/results.jsonl")), key=lambda r: number(r["version"]))
majors = list(dict.fromkeys(major(r["version"]) for r in builds))
toggles = json.load(open(here + "/toggles/toggles.json"))["toggles"]
# What the loader says on a Mac when it makes the change; without it, toggles.json's "ran" counts.
SAID = {
    "loads": "kernel collection at", "fresh": "zeroing found 1 times", "chunk": "now 16 MB", "pages-later": "are freed 5000 ms later", "fast-ipi": "between processors found 1 times, taken out",
    "set-buckets": r"vm_page_bucket_count = ", "set-preheat": r"preheat_min_bytes = ", "clock": "driver taken out", "kld": "KB of the kernel's start stay", "panic": r"in [1-9] places",
    "nest": r"region_\w+: [1-9] times", "keepsyms": "no __LINKEDIT in memory", "trim": "kext list", "kexts": r"[1-9]\d* kexts left out", "commpage": "gets its first write before", "firewall": "isn't loaded at the start",
}
ran = {}
for r in builds:
    name = here + "/results/" + r["build"]
    if os.path.exists(name + ".json") and json.load(open(name + ".json")).get("passed"):
        ran[r["build"]] = open(name + ".txt", errors="replace").read()


def within(v, span):
    for part in span.split(","):
        low, _, high = part.partition("-")
        high = high or low
        if number(v)[:len(number(low))] >= number(low) and number(v)[:len(number(high))] <= number(high):
            return True
    return False


def fits(t, r):
    if "only" in t and not within(r["version"], t["only"]):
        return None
    if "needs" in t and not r[t["needs"]]:
        return None
    if "check" not in t:
        return True
    said = str(r.get(t["check"], "no"))
    return said != "none" and not re.match("no|unknown|missing", said)


def started(t, r):
    """Has this build started on a Mac with the change?"""
    if r["build"] not in ran or not fits(t, r):
        return False
    said = SAID.get(t.get("check"))
    return bool(re.search(said, ran[r["build"]])) if said else within(r["version"], t["ran"])


def cell(t, m):
    if "fails" in t and within(m, t["fails"]):
        return "**stops**"
    mine = [r for r in builds if major(r["version"]) == m]
    good = [bool(fits(t, r)) for r in mine]
    if all(fits(t, r) is None for r in mine):
        return "–"
    if not any(good):
        return "no"
    word = "**yes**" if any(started(t, r) for r in mine) else "fits"
    if all(good):
        return word
    first = good.index(True)
    if all(good[first:]):
        return "%s from %s" % (word, mine[first]["version"])
    if all(good[:sum(good)]):
        return "%s to %s" % (word, mine[sum(good) - 1]["version"])
    return "%s, %d of %d" % (word, sum(good), len(good))


def spans(test):
    out, start = [], None
    for r in builds + [None]:
        if r and test(r):
            start, last = start or r["version"], r["version"]
        elif start:
            out.append(start if start == last else start + "-" + last)
            start = None
    return ",".join(out) or "-"


def on(t):
    """A start with it on a Mac proves a change for the whole release, or for the versions that "proves" names."""
    proven = {major(r["version"]) for r in builds if started(t, r)}
    return lambda r: bool(fits(t, r)) and within(r["version"], t.get("proves", "10-99")) and (major(r["version"]) in proven or within(r["version"], t.get("also", "0"))) and not ("fails" in t and within(r["version"], t["fails"]))


def table(rows):
    lines = ["| Change | " + " | ".join(majors) + " |", "|---" * (len(majors) + 1) + "|"]
    for t in rows:
        lines.append("| %s%s | %s |" % (t["what"], " (%d)" % t["entry"] if t["entry"] else "", " | ".join(cell(t, m) for m in majors)))
    return "\n".join(lines)


groups = {"all": [], "most": [], "few": [], "one": [], "none": []}
for t in toggles:
    n = sum(any(on(t)(r) for r in builds if major(r["version"]) == m) for m in majors)
    groups["all" if n == len(majors) else "most" if n >= 5 else "few" if n > 1 else "one" if n else "none"].append(t)

tsv = ["# Written by compat/ci/toggles-table.py: one line per setting. VALUE holds for the macOS versions under ON, OFF for all others (- is empty). A version that isn't here gets the",
       "# lines whose span reaches the newest one here, those of KIND speed only if it is the same release (26.8 after 26.7.5, not 27). TRY: the change's place is found there, but no start on a Mac has shown it yet.",
       "# Of several lines with one SETTING the last that is on counts; those of UVM_VMM_SET and BOOT_ARGS go together, with commas and spaces. WHEN: at a VM's start, or when the base image is made. ENTRY: docs/boot-decisions.md.",
       "#NEWEST\t" + builds[-1]["version"], "\t".join(("#NAME", "KIND", "WHEN", "SETTING", "VALUE", "OFF", "ON", "TRY", "ENTRY"))]
for t in toggles:
    here_on = on(t)
    could = lambda r: bool(fits(t, r)) and not here_on(r) and not ("fails" in t and within(r["version"], t["fails"]))
    for when, setting, value, off in t.get("settings", []):
        tsv.append("\t".join((t["name"], t["kind"], when, setting, value or "-", off or "-", spans(here_on), spans(could), str(t["entry"] or "-"))))

parts = {"boot": table([t for t in toggles if t["kind"] == "boot"]), "works": table([t for t in toggles if t["kind"] == "works"]), "speed": table([t for t in toggles if t["kind"] == "speed"]),
         "notes": "\n".join("- **%s:** %s." % (t["what"], t["note"].rstrip(".")) for t in toggles if "note" in t),
         "groups": "\n".join("- **%s** (%d): %s." % (title, len(groups[g]), "; ".join("%s%s" % (t["what"], "" if g in ("all", "none") else " [" + spans(on(t)) + "]") for t in groups[g]) or "none")
                             for g, title in (("all", "Every version, 10.8 to 26"), ("most", "Most versions"), ("few", "A few versions"), ("one", "One release only"), ("none", "None")) if groups[g]),
         "count": "%d builds from %s to %s, read on %s" % (len(builds), builds[0]["version"], builds[-1]["version"], "Linux")}
old = open(here + "/../docs/version-toggles.md").read() if os.path.exists(here + "/../docs/version-toggles.md") else ""
new = old
for name, text in parts.items():
    new = re.sub(r"(<!-- %s -->)(\n?).*?<!-- end -->" % name, lambda m: m.group(1) + m.group(2) + text + m.group(2) + "<!-- end -->", new, flags=re.S)
tsv = "\n".join(tsv) + "\n"
place = here + "/toggles/toggles.tsv"
if "--check" in sys.argv:
    sys.exit(0 if new == old and os.path.exists(place) and open(place).read() == tsv else "run compat/ci/toggles-table.py")
open(place, "w").write(tsv)
if old:
    open(here + "/../docs/version-toggles.md", "w").write(new)
print(parts["groups"])
