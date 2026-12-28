#!/usr/bin/env python3
"""calls.py KERNEL NAME...: which functions of KERNEL (recovery's boot.kc or one of ours) call each NAME directly. With none, the compiler has put the
function's body into its callers, and changing the function changes nothing."""
import bisect, struct, sys

data = open(sys.argv[1], "rb").read()
names, code = [], []
at = 32
for _ in range(struct.unpack_from("<I", data, 16)[0]):
    kind, size = struct.unpack_from("<2I", data, at)
    if kind == 0x19:
        start, _, offset, length, _, prot = struct.unpack_from("<4Q2I", data, at + 24)
        if prot & 4:
            code.append((start, offset, length))
    elif kind == 2:
        symbols, count, strings, _ = struct.unpack_from("<4I", data, at + 8)
        for i in range(count):
            name, sort, _, _, value = struct.unpack_from("<IBBHQ", data, symbols + 16 * i)
            if value and not sort & 0xe0 and sort & 0xe == 0xe:
                names.append((value, data[strings + name:data.index(b"\0", strings + name)].decode()))
    at += size
names.sort()
where = {name: value for value, name in names}
callers = {where[n]: {} for n in sys.argv[2:] if n in where}
for start, offset, length in code:
    i = data.find(b"\xe8", offset, offset + length)
    while i >= 0 and i + 5 <= offset + length:
        to = start + i - offset + 5 + struct.unpack_from("<i", data, i + 1)[0]
        if to in callers:
            by = names[bisect.bisect_right(names, (start + i - offset, "\x7f")) - 1][1]
            callers[to][by] = callers[to].get(by, 0) + 1
        i = data.find(b"\xe8", i + 1, offset + length)
for n in sys.argv[2:]:
    print(n, "isn't there" if n not in where else "called by " + (", ".join(f"{k} {v}" for k, v in sorted(callers[where[n]].items())) or "nobody"))
