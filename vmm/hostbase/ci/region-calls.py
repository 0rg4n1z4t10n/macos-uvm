#!/usr/bin/env python3
"""region-calls.py KERNEL: where a kernel makes the shared region's map, for pages_before_their_hash() in kcboot.c. Reads an unpacked Intel kernel collection.
Prints names and places, and the few bytes before a call that say what it is told; nothing else of Apple's."""
import re, struct, sys

k = open(sys.argv[1], "rb").read()
name = lambda at: k[at:k.index(b"\0", at)].decode("latin1")


def commands(h):
    at = h + 32
    for _ in range(struct.unpack_from("<I", k, h + 16)[0]):
        cmd, size = struct.unpack_from("<2I", k, at)
        yield cmd, at
        at += size


h = next((struct.unpack_from("<Q", k, at + 16)[0] for cmd, at in commands(0) if cmd == 0x80000035 and name(at + struct.unpack_from("<I", k, at + 24)[0]) == "com.apple.kernel"), 0)
symbols, segments = {}, []
for cmd, at in commands(h):
    if cmd == 2:
        so, n, sto, _ = struct.unpack_from("<4I", k, at + 8)
        for i in range(n):
            x, t, _, _, v = struct.unpack_from("<IBBHQ", k, so + 16 * i)
            if t & 0x0E == 0x0E and not t & 0xE0:
                symbols.setdefault(name(sto + x), v)
    elif cmd == 0x19:
        segments.append((k[at + 8:at + 24].rstrip(b"\0").decode(), *struct.unpack_from("<4Q", k, at + 24), struct.unpack_from("<2I", k, at + 56)[1]))
places = sorted((v, n) for n, v in symbols.items())
values = [v for v, _ in places]
import bisect


def inside(a):
    i = bisect.bisect_right(values, a) - 1
    return "%s+%#x" % (places[i][1], a - values[i]) if i >= 0 else "?"


print(re.search(rb"Darwin Kernel Version [^:]*", k)[0].decode(), "%d symbols" % len(symbols))
print("names:", " ".join(sorted(n for n in symbols if re.search("shared_region.*(create|lookup|enter|init)|cs_enforce", n))))
wanted = {v: n for n, v in symbols.items() if re.fullmatch("_(pmap_set_vm_map_cs_enforced|vm_map_cs_enforcement_set|pmap_get_vm_map_cs_enforced|vm_map_cs_enforcement|vm_shared_region_create)", n)}
lookup, end = symbols.get("_vm_shared_region_lookup", 0), 0
if lookup:
    end = next(v for v in values if v > lookup)
    print("lookup: %d bytes" % (end - lookup))
for seg, va, _, fo, fs, prot in segments:
    if not prot & 4:
        continue
    print("segment", seg, hex(va), fs)
    for m in re.finditer(rb"[\xe8\xe9]", k[fo:fo + fs]):
        i = m.start()
        if i + 5 > fs:
            break
        a = va + i
        target = a + 5 + struct.unpack_from("<i", k, fo + i + 1)[0]
        if target in wanted:
            print("  %s %s at %s, before it: %s" % ({0xe8: "call", 0xe9: "jump"}[k[fo + i]], wanted[target], inside(a), k[fo + i - 20:fo + i].hex(" ")))
        elif lookup <= a < end and target in symbols.values():
            print("  lookup+%#x: %s" % (a - lookup, inside(target)))
