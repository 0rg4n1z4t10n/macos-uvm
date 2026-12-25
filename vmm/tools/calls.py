#!/usr/bin/env python3
"""calls.py KC FUNCTION...: which functions each of these kernel functions calls or jumps to, by name, in order. Names and offsets only."""
import bisect
import struct
import sys

LC_SYMTAB, LC_SEGMENT_64, LC_FILESET_ENTRY = 0x2, 0x19, 0x80000035


def commands(data, at):
    count = struct.unpack_from("<I", data, at + 16)[0]
    at += 32
    for _ in range(count):
        cmd, size = struct.unpack_from("<II", data, at)
        yield cmd, at
        at += size


def main(kc, *functions):
    data = open(kc, "rb").read()
    kernel, segments, names = 0, [], {}
    for cmd, at in commands(data, 0):
        if cmd == LC_SEGMENT_64:
            segments.append(struct.unpack_from("<4Q", data, at + 24))
        if cmd == LC_FILESET_ENTRY:
            where = struct.unpack_from("<Q", data, at + 16)[0]
            name = at + struct.unpack_from("<I", data, at + 24)[0]
            if data[name:data.index(b"\0", name)] == b"com.apple.kernel":
                kernel = where
    for cmd, at in commands(data, kernel):
        if cmd == LC_SYMTAB:
            symbols, count, strings, _ = struct.unpack_from("<4I", data, at + 8)
            for i in range(count):
                strx, kind, _, _, value = struct.unpack_from("<IBBHQ", data, symbols + 16 * i)
                if kind & 0xEE == 0xE:
                    names.setdefault(value, data[strings + strx:data.index(b"\0", strings + strx)].decode(errors="replace"))
    starts = sorted(names)
    by_name = {name: value for value, name in names.items()}
    print("%d symbols" % len(starts))
    for function in functions:
        start = by_name.get(function)
        if start is None:
            print("%s: no such symbol; alike: %s" % (function, " ".join(n for n in by_name if function.strip("_") in n) or "none"))
            continue
        end = starts[bisect.bisect_right(starts, start)]
        offset = next(f + start - va for va, _, f, size in segments if va <= start < va + size)
        code = data[offset:offset + end - start]
        print("%s: %d bytes" % (function, len(code)))
        for i in range(len(code) - 4):
            if code[i] in (0xE8, 0xE9):
                to = start + i + 5 + struct.unpack_from("<i", code, i + 1)[0]
                if to in names:
                    print("  +%#x %s %s" % (i, "call" if code[i] == 0xE8 else "jump", names[to]))


main(*sys.argv[1:])
