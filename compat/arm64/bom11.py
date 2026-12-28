#!/usr/bin/env python3
"""bom11.py PATTERN VERSION...: which files of whole updates of macOS (otas.json, by version or build) have a path that fits PATTERN, by the update's own list of its files, without fetching the rest. Paths and sizes only."""
import json, re, struct, sys, zipfile
from update11 import whole


def files(b):
    """{path: size} of a list of files in Apple's BOM form."""
    _, _, _, index, _, names, _ = struct.unpack_from(">8s6I", b)
    block = lambda i: (lambda at, n: b[at:at + n])(*struct.unpack_from(">2I", b, index + 4 + 8 * i))
    n, p, first = struct.unpack_from(">I", b, names)[0], names + 4, {}
    for _ in range(n):
        i, l = struct.unpack_from(">IB", b, p)
        first[b[p + 5:p + 5 + l].decode()] = i
        p += 5 + l
    page = block(struct.unpack_from(">4sII", block(first["Paths"]))[2])
    while not struct.unpack_from(">H", page)[0]:
        page = block(struct.unpack_from(">I", page, 12)[0])
    seen, out = {}, {}
    while True:
        _, count, after, _ = struct.unpack_from(">2H2I", page)
        for i in range(count):
            info, name = (block(x) for x in struct.unpack_from(">2I", page, 12 + 8 * i))
            number, more = struct.unpack_from(">2I", info)
            parent, = struct.unpack_from(">I", name)
            seen[number] = parent, name[4:].split(b"\0")[0].decode("utf-8", "replace")
            more = block(more)
            out[number] = struct.unpack_from(">I", more, 18)[0] if more[0] == 1 else None
        if not after:
            break
        page = block(after)

    def path(n):
        parts = []
        while n in seen:
            n, name = seen[n]
            parts.append(name)
        return "/".join(reversed(parts))
    return {path(n): s for n, s in out.items() if s is not None}


want, all_ = re.compile(sys.argv[1]), json.load(open("otas.json"))
for v in sys.argv[2:]:
    for e in [e for e in all_ if v in (e["version"], e["build"])]:
        r = whole.cache.Remote(e["url"])
        z = zipfile.ZipFile(r)
        boms = [n for n in z.namelist() if n.endswith(".bom")]
        for n in boms:
            try:
                f = files(z.read(n))
            except (KeyError, struct.error, IndexError) as x:
                print("##", e["version"], e["build"], n, "not read:", repr(x))
                continue
            got = sorted(p for p in f if want.search(p))
            print("##", e["version"], e["build"], n, len(f), "files,", len(got), "fit")
            for p in got:
                print("  ", f[p], p)
