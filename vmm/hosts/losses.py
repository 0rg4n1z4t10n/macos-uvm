#!/usr/bin/env python3
"""losses.py [TSV]: after how many VM starts GitHub's Macs went silent, from the sessions' vmm-logs branches in this clone (git fetch origin '+refs/heads/vmm-logs/*:refs/remotes/origin/vmm-logs/*').

A session keeps one ready*.txt for each Mac, with a line for each start whose VM answered. Starts that never answered, and those of uvm build, are missing, so counts are a little low.
The kernel stream's sessions kept no such lines. Theirs are counted from the logs' ROW lines, each start once: many of its scripts print all rows of the Mac again at their end.
Writes a line for each Mac to TSV and prints how many Macs were lost after each number of starts. Reads nothing that identifies a Mac."""
import collections, json, re, statistics, subprocess, sys, time


def git(*a):
    return subprocess.run(["git", *a], capture_output=True).stdout.decode("utf8", "replace")


def stamp(text):
    return time.mktime(time.strptime(text.replace(" UTC", "").strip(), "%a %b %d %H:%M:%S %Y")) - time.timezone


def macs():
    for branch in git("for-each-ref", "--format=%(refname)", "refs/remotes/origin/vmm-logs").split():
        run = branch.split("vmm-logs/")[1]
        files = git("ls-tree", "--name-only", branch).split()
        kept = sorted((f for f in files if re.fullmatch(r"ready(-\d+)?\.txt", f)), key=lambda f: int((re.findall(r"\d+", f) or [999])[0]))
        logs = sorted(f for f in files if re.fullmatch(r"\d{3}\.log", f))
        for f in kept:
            text = git("show", branch + ":" + f)
            began = re.search(r"^ready at (.*)$", text, re.M)
            starts = [json.loads(l[l.index("{"):])["host_time"] for l in text.splitlines() if re.search(r'\{"host_time".*\}$', l)]
            if not began or not starts:
                continue
            lost = f != "ready.txt" or not re.search(r"^\[exit", git("show", branch + ":" + logs[-1]) if logs else "", re.M)
            macos = re.search(r"macOS (\S+?),", text)
            yield run, kept.index(f) + 1, macos[1] if macos else "?", len(starts), round((starts[-1] - stamp(began[1])) / 60, 1), "lost" if lost else "ended"


def kernel_macs():
    for branch in git("for-each-ref", "--format=%(refname)", "refs/remotes/origin/vmm-logs").split():
        run = branch.split("vmm-logs/")[1]
        logs = [f for f in git("ls-tree", "--name-only", branch).split() if re.fullmatch(r"\d{3}(-lost\d+)?\.log", f)]
        if not re.search(r"-kernel(26)?$", run) or not logs:
            continue
        seen, count, mac = set(), 0, 1
        for f in sorted(logs, key=lambda f: (f[:3], int((re.findall(r"lost(\d+)", f) or [999])[0]))):
            text = git("show", branch + ":" + f)
            for l in re.findall(r"^ROW (?!tag )(\S+ +[^|\n]*\d)", text, re.M):
                count += l not in seen
                seen.add(l)
            if "lost" in f:
                yield run, mac, "26" if run.endswith("26") else "15.8.3", count, "-", "lost"
                count, mac = 0, mac + 1
        yield run, mac, "26" if run.endswith("26") else "15.8.3", count, "-", "ended" if re.search(r"^\[exit", text, re.M) else "lost"


known = list(macs())
rows = known + [r for r in kernel_macs() if r[3] and r[0] not in {k[0] for k in known}]
if len(sys.argv) > 1:
    with open(sys.argv[1], "w") as out:
        out.write("run\tmac\tmacos\tanswered\tminutes\tend\n" + "".join("\t".join(map(str, r)) + "\n" for r in rows))
lost = [r for r in rows if r[5] == "lost"]
print("%d Macs, %d starts, %d Macs lost" % (len(rows), sum(r[3] for r in rows), len(lost)))
at, left = collections.Counter(r[3] for r in lost), 1.0
print("starts  Macs  lost next  still there")
for k in range(max(r[3] for r in rows) + 1):
    there = sum(r[3] >= k for r in rows)
    left *= 1 - at[k] / there
    print("%6d %5d %10d %11.0f%%" % (k, there, at[k], 100 * left))
for v in sorted({r[2][:2] for r in lost}):
    n = [r[3] for r in lost if r[2][:2] == v and r[3] >= 12]
    print("macOS %s: %d lost after 12 or more, middle %s" % (v, len(n), statistics.median(n) if n else "-"))
