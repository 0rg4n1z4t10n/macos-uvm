#!/usr/bin/env python3
"""trace.py RECOVERY_ROOT DTRACE_LOG: host files a traced run opened that recovery lacks.

The log has "execname<TAB>path" lines. Prints them by folder, with sizes, and
which programs opened them.
"""
import collections, os, re, sys

root, log = sys.argv[1:3]
used = collections.defaultdict(set)
for line in open(log, errors="replace"):
    prog, _, path = line.rstrip("\n").partition("\t")
    if path.startswith("/") and re.match(r"/(System|usr|bin|sbin|Library|private/etc|etc|private/var/db)/", path):
        used[os.path.normpath(path)].add(prog)
lack = {}
for path, by in used.items():
    data = re.sub(r"^/(Library|private|etc|var|opt|Users)(?=/|$)", r"/System/Library/Templates/Data/\1", path).replace("/Data/etc", "/Data/private/etc")
    if os.path.exists(path) and not os.path.exists(root + path) and not os.path.exists(root + data):
        lack[path] = by
print("opened %d system paths, %d exist here and not in recovery" % (len(used), len(lack)))
groups = collections.defaultdict(lambda: [0, 0, set()])
for path, by in lack.items():
    m = re.match(r"^(/.*?\.(?:framework|bundle|app|xpc|kext|plugin|appex|simruntime|simdevicetype))(/|$)", path)
    g = groups[m.group(1) if m else os.path.dirname(path)]
    g[0] += 1
    g[1] += os.path.getsize(path) if os.path.isfile(path) else 0
    g[2] |= by
for name, (n, size, by) in sorted(groups.items()):
    print("%-110s %4d files %8d KB  %s" % (name, n, size // 1024, ",".join(sorted(by))[:90]))
