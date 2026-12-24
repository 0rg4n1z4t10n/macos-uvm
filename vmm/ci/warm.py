#!/usr/bin/env python3
"""The list for pid1.c's warm(), from what resident -l says of each file: warm.py FILE=LIST... > warm
Ranges with less than 32 KB between them become one. A library cache's last range, its signature, is needed first."""
import sys

for arg in sys.argv[1:]:
    path, name = arg.split("=", 1)
    ranges = []
    for line in open(name):
        start, size = map(int, line.split())
        if ranges and start - ranges[-1][1] < 32:
            ranges[-1][1] = start + size
        else:
            ranges.append([start, start + size])
    if "dyld_shared_cache" in path:
        ranges.insert(0, ranges.pop())
    if ranges:
        print(path)
        for start, end in ranges:
            print(start, end - start)
