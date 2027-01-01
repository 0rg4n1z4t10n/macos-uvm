#!/usr/bin/env python3
"""Prints a table of medians from measure.sh's folder: one row a job, one column a way to run it."""
import collections
import pathlib
import re
import statistics
import sys

ORDER = ["native", "user-arm64", "user-amd64", "box64-amd64", "vm-amd64-kvm", "vm-arm64-kvm", "vm-amd64", "vm-arm64", "vm-arm64-slow-signatures"]


def read(folder):
    found = collections.defaultdict(lambda: collections.defaultdict(list))
    for path in sorted(pathlib.Path(folder).glob("*.[0-9]")):
        for line in path.read_text(errors="replace").splitlines():
            if m := re.match(r"BENCH (.+) = ([0-9.]+)", line):
                found[m[1]][path.stem].append(float(m[2]))
    return found


def main():
    found = read(sys.argv[1])
    ways = [w for w in ORDER if any(w in row for row in found.values())]
    print("| | " + " | ".join(ways) + " |")
    print("|---" * (len(ways) + 1) + "|")
    for job, row in found.items():
        print(f"| {job} | " + " | ".join(f"{statistics.median(row[w]):.4g}" if w in row else "" for w in ways) + " |")


main()
