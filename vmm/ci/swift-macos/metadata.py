#!/usr/bin/env python3
"""metadata.py PROGRAM: whether the linker kept Swift's types whole: before the place that a type's symbol (...VN, ...ON) names stands the address of its value witnesses, after it its kind and
its descriptor. zig's linker with -dead_strip threw the second part away, and every program stopped at its first use of a type (release 0.0.8's trial)."""
import struct
import sys


def main(path):
    data = open(path, "rb").read()
    segments, symbols, at = [], {}, 32
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        command, size = struct.unpack_from("<II", data, at)
        if command == 0x19:
            segments.append(struct.unpack_from("<QQQQ", data, at + 24))
        elif command == 2:
            table, count, strings, _ = struct.unpack_from("<4I", data, at + 8)
            for i in range(count):
                name, kind, _, _, value = struct.unpack_from("<IBBHQ", data, table + 16 * i)
                if kind & 0x0E == 0x0E and not kind & 0xE0:
                    symbols[data[strings + name:data.index(b"\0", strings + name)].decode()] = value
        at += size

    def word(address):
        start, _, offset, _ = next(s for s in segments if s[0] <= address < s[0] + s[1])
        return struct.unpack_from("<Q", data, offset + address - start)[0]

    whole = broken = 0
    for name, full in symbols.items():
        if name.startswith("_$s") and name.endswith(("VMf", "OMf")):
            descriptor = symbols.get(name[:-1] + "n")
            if descriptor is None:
                continue
            fields = [word(full + 8 * i) for i in range(4)]
            if fields[2] in (0x200, 0x201) and fields[3] & 0xFFFFFFFF == descriptor & 0xFFFFFFFF:
                whole += 1
            else:
                broken += 1
    print("%s: %d types whole, %d broken" % (path, whole, broken))
    return broken > 0 or whole == 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
