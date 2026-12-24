#!/usr/bin/env python3
"""Where a kernel asks for zeroed memory as pmap_init does (movl $0x200181, %ecx; call): zeroing.py COLLECTION...
Prints for each place the nearest symbol before it, if the collection has symbols. Then every constant inside pmap_init that has
KMA_ZERO, KMA_KOBJECT and KMA_PERMANENT set, with the byte before it, in case the compiler put the flags elsewhere."""
import bisect, struct, sys

CODE = bytes.fromhex("b981012000e8")


def commands(kc, mh):
    at = mh + 32
    for _ in range(struct.unpack_from("<I", kc, mh + 16)[0]):
        cmd, size = struct.unpack_from("<2I", kc, at)
        yield cmd, at
        at += size


for path in sys.argv[1:]:
    kc = open(path, "rb").read()
    kernel = next(struct.unpack_from("<Q", kc, at + 16)[0] for cmd, at in commands(kc, 0) if cmd == 0x80000035
                  and kc[at + struct.unpack_from("<I", kc, at + 24)[0]:].startswith(b"com.apple.kernel\0"))
    segments, symbols, uuid = [], [], ""
    for cmd, at in commands(kc, kernel):
        if cmd == 0x19:
            vm, _, off, size = struct.unpack_from("<4Q", kc, at + 24)
            segments.append((kc[at + 8:at + 24].rstrip(b"\0").decode(), vm, off, size))
        elif cmd == 0x1b:
            uuid = kc[at + 8:at + 24].hex()
        elif cmd == 2:
            symoff, count, stroff, _ = struct.unpack_from("<4I", kc, at + 8)
            for i in range(count):
                strx, kind, _, _, value = struct.unpack_from("<I2BHQ", kc, symoff + 16 * i)
                if kind & 0xee == 0xe:
                    symbols.append((value, kc[stroff + strx:kc.index(b"\0", stroff + strx)].decode("ascii", "replace")))
    symbols.sort()
    print("%s: kernel %s, %d symbols, pmap_init %s" % (path, uuid, len(symbols), "there" if any(n == "_pmap_init" for _, n in symbols) else "missing"))
    for name, vm, off, size in segments:
        at = kc.find(CODE, off, off + size)
        while at >= 0:
            where = vm + at - off
            i = bisect.bisect_right(symbols, (where, "\x7f")) - 1
            print("  %s %#x %s" % (name, where, "%s+%#x" % (symbols[i][1], where - symbols[i][0]) if i >= 0 else ""))
            at = kc.find(CODE, at + 1, off + size)
    for value, name in symbols:
        if name != "_pmap_init":
            continue
        end = next(v for v, _ in symbols if v > value)
        off = next(o + value - vm for _, vm, o, size in segments if vm <= value < vm + size)
        body = kc[off:off + end - value]
        print("  pmap_init: %d bytes" % len(body))
        for i in range(2, len(body) - 8):
            v = struct.unpack_from("<I", body, i)[0]
            if v & 0x200180 == 0x200180 and v < 0x1000000:
                print("    +%#x: %#x after %s, call %+d bytes on" % (i, v, body[i - 2:i].hex(), body.find(b"\xe8", i + 4) - i - 4))
