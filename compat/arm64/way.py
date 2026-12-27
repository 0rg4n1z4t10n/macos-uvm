#!/usr/bin/env python3
"""way.py CACHES LIBRARY[,LIBRARY...] FROM TO [AVOID]: the shortest ways from the functions whose name matches FROM to the function TO through these libraries of macOS's shared cache, messages between objects included (a
message goes to every class here that knows it). AVOID: names not to go through. Writes the functions between the two with whom they call to way.json, so that two versions can be compared. No code."""
import json, re, sys
from collections import deque
from library import Library
from links import Cache


def main():
    cache, start, to, avoid = Cache(sys.argv[1]), re.compile(sys.argv[3]), sys.argv[4], re.compile(sys.argv[5] if len(sys.argv) > 5 else "$^")
    calls, methods, blocks = {}, {}, {}
    for path in sys.argv[2].split(","):
        l = Library(cache, next(p for p in cache.images if p.endswith(path)))
        for f in l.starts:
            me = l.name(f, 0)
            calls.setdefault(me, []).extend(re.sub(r"\(0x[^)]*\)$", "", t) for t in l.function(f) if re.match(r"[_+-]", t))
            m = re.match(r"[+-]\[\S+ (\S+)\]$", me)
            if m:
                methods.setdefault(m[1], []).append(me)
            b = re.match(r"_+(?:\d+)?(_.*?|[+-]\[.*\])_block_invoke", me)
            if b:
                blocks.setdefault(b[1], []).append(me)

    def after(f):
        for t in calls.get(f, ()):
            if t.startswith("_objc_msgSend$"):
                yield from methods.get(t[14:], ())
            else:
                yield t
        yield from blocks.get(f, ())

    before = {}
    for f in calls:
        if not avoid.search(f):
            for t in after(f):
                before.setdefault(t, set()).add(f)
    far, line = {to: (0, None)}, deque([to])
    while line:
        t = line.popleft()
        for f in before.get(t, ()):
            if f not in far:
                far[f] = (far[t][0] + 1, t)
                line.append(f)
    for f in sorted((f for f in far if start.search(f)), key=lambda f: far[f][0])[:6]:
        print(far[f][0], "calls:")
        while f:
            print("  ", f[:150])
            f = far[f][1]
    seen, line = {f for f in calls if start.search(f)}, deque(f for f in calls if start.search(f))
    while line:
        for t in after(line.popleft()):
            if t not in seen and t in far:
                seen.add(t)
                line.append(t)
    print(len(seen), "functions in between")
    json.dump({f: calls.get(f, []) for f in seen}, open("way.json", "w"))


if __name__ == "__main__":
    main()
