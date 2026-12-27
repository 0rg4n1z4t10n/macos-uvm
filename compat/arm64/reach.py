#!/usr/bin/env python3
"""reach.py CACHES LIBRARY[,LIBRARY...] FUNCTION [DEPTH]: which functions of a library in macOS's shared cache come to FUNCTION, by whom they call. One line per function: how many calls away, and through whom. A block counts as its
owner's call. Of a second library, those that call into the first one's, and so on. No code."""
import re, sys
from library import Library
from links import Cache


def callers(cache, path, targets):
    lib = next((p for p in cache.images if p.endswith(path)), None)
    if not lib:
        return {}, {}
    l, graph = Library(cache, lib), {}
    for f in l.starts:
        me = l.name(f, 0)
        for t in l.function(f):
            m = re.match(r"([_+-][^ ('\"]*(?:\[[^\]]*\])?)", t)
            if m:
                graph.setdefault(m[1], set()).add(me)
        b = re.match(r"_+(?:\d+)?(_.*?|[+-]\[.*\])_block_invoke", me)
        if b:
            graph.setdefault(me, set()).add(b[1])
    far, new, n = {t: (0, "") for t in targets}, list(targets), 0
    while new:
        n, seen = n + 1, []
        for t in new:
            for c in graph.get(t, ()):
                if c not in far:
                    far[c] = (n, t)
                    seen.append(c)
        new = seen
    return far, graph


def main():
    cache, depth = Cache(sys.argv[1]), int(sys.argv[4]) if len(sys.argv) > 4 else 99
    far, first = {sys.argv[3]: (0, "")}, True
    for path in sys.argv[2].split(","):
        new, _ = callers(cache, path, list(far))
        new = {f: x for f, x in new.items() if f not in far}
        print("##", path.split("/")[-1], len(new), "functions come to", sys.argv[3] if first else "those")
        for f, (n, by) in sorted(new.items(), key=lambda x: (x[1][0], x[0])):
            if n <= depth:
                print(n, f, "<-", by)
        far, first = {**far, **new}, False


if __name__ == "__main__":
    main()
