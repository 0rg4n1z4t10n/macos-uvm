#!/usr/bin/env python3
"""around.py VERSION LIBRARY COMPAT OUT KERNEL PLACE...: where a kernel of macOS 11 was, from the "called from" lines of a VM that ended. PLACE is the address less that of the exception vectors (vbar in the same lines), in hex.
The arguments before KERNEL are card.py's. Says for each place the function it's in, whom it called and the texts that the function names just before. Names, texts and offsets only, no code."""
import bisect, ctypes, os, re, struct, sys
kernel, places = sys.argv[5], [int(x, 16) for x in sys.argv[6:]]
sys.argv[5:] = []
import card
from capstone import CS_ARCH_ARM64, CS_MODE_ARM, Cs

_, vol = card.volume(card.version)
os.makedirs("/tmp/kernels", exist_ok=True)
assert card.c.volume_copy(vol, b"/System/Library/Kernels/" + kernel.encode(), b"/tmp/kernels/" + kernel.encode()) > 0
b = open("/tmp/kernels/" + kernel, "rb").read()
at, segments, names, starts = 32, [], {}, []
for _ in range(struct.unpack_from("<I", b, 16)[0]):
    c, s = struct.unpack_from("<2I", b, at)
    if c == 0x19:
        segments.append((b[at + 8:at + 24].rstrip(b"\0").decode(), *struct.unpack_from("<4Q", b, at + 24)))
    if c == 2:
        table, n, text, _ = struct.unpack_from("<4I", b, at + 8)
        for i in range(n):
            x, kind, _, _, value = struct.unpack_from("<IBBHQ", b, table + 16 * i)
            if kind & 0x0E == 0x0E and not kind & 0xE0:
                names[value] = b[text + x:b.index(b"\0", text + x)].decode()
    if c == 0x26:
        p, n = struct.unpack_from("<2I", b, at + 8)
        end, a = p + n, segments[0][1]
        while p < end:
            v = shift = 0
            while True:
                x = b[p]; p += 1; v |= (x & 127) << shift; shift += 7
                if x < 128: break
            if not v: break
            a += v; starts.append(a)
    at += s
_, base, size, off, _ = next(s for s in segments if s[0] == "__TEXT_EXEC")
code = struct.unpack_from("<%dI" % (size // 4), b, off)
call = lambda a: 0 <= a - base < size and (code[(a - base) // 4] >> 26 == 0x25 or code[(a - base) // 4] & 0xFFFFF000 == 0xD63F0000 or code[(a - base) // 4] & 0xFEFFF000 == 0xD63F0000)
found = [v for v in range(base & ~0x7FF, base + size, 0x800) if all(call(v + p - 4) for p in places)]
print(kernel, "of", card.version, "%d names, %d functions, vectors at" % (len(names), len(starts)), [hex(v - base) for v in found])
assert len(found) == 1
order, md = sorted(names), Cs(CS_ARCH_ARM64, CS_MODE_ARM)


def file_at(a):
    return next((o + a - v for _, v, _, o, z in segments if v <= a < v + z), None)


def name(a):
    i = bisect.bisect_right(starts, a) - 1
    j = bisect.bisect_right(order, a) - 1
    near = "" if j < 0 else names[order[j]] if order[j] == starts[i] else "after " + names[order[j]]
    return "function %#x (%s) +%#x" % (starts[i] - found[0], near, a - starts[i])


def said(first, last):
    pages, out = {}, []
    for i in md.disasm(b[file_at(first):file_at(first) + last - first], first):
        m = re.match(r"(x\d+), #(0x[0-9a-f]+)$", i.op_str)
        if i.mnemonic == "adrp" and m:
            pages[m[1]] = int(m[2], 16)
        m = re.match(r"(x\d+), (x\d+), #(0x[0-9a-f]+|\d+)$", i.op_str)
        if i.mnemonic == "add" and m and m[2] in pages:
            o = file_at(pages[m[2]] + int(m[3], 0))
            t = b[o:b.index(b"\0", o)] if o else b""
            if len(t) > 5 and all(9 <= x < 127 for x in t):
                out.append(t.decode())
    return out


def target(a):
    w = code[(a - base) // 4]
    return a + ((w & 0x3FFFFFF ^ 0x2000000) - 0x2000000) * 4 if w >> 26 == 0x25 else 0


for p in places:
    a = found[0] + p
    f = starts[bisect.bisect_right(starts, a) - 1]
    t = target(a - 4)
    print("%#x in %s, calls %s, says %s" % (p, name(a), name(t) if t else "by a pointer", said(max(f, a - 200), a)))
print("\nwhat the callers' other calls say:")
for p in places:
    a = found[0] + p
    i = bisect.bisect_right(starts, a) - 1
    for x in range(starts[i], starts[i + 1], 4):
        t = target(x)
        if t in starts:
            k = starts.index(t)
            words = said(t, min(starts[k + 1], t + 160))
            if words: print("%#x at +%#x -> %s: %s" % (p, x - starts[i], name(t), words[:3]))
