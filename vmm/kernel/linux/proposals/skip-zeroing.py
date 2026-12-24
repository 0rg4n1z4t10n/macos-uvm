#!/usr/bin/env python3
"""0202's effect on a kernel that isn't rebuilt: skip-zeroing.py KERNEL OUT      (a plain x86_64 kernel of our own)

pmap_init() asks for its tables with one constant, KMA_NOFAIL | KMA_ZERO | KMA_KOBJECT | KMA_PERMANENT, in the fourth
argument (ecx) of a call. Without KMA_ZERO the memory isn't zeroed. That's one bit in one byte. Changes nothing and
fails unless the place is found exactly once. Only for memory that is known to be zero: see NOTES-0202.md.
"""
import struct
import sys

FLAGS, ZERO = 0x200181, 0x80


def pmap_init(data):
    ncmds, at = struct.unpack_from("<I", data, 16)[0], 32
    sections, symbols = [], None
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<2I", data, at)
        if cmd == 0x19:
            for i in range(struct.unpack_from("<I", data, at + 64)[0]):
                sections.append(struct.unpack_from("<2QI", data, at + 72 + 80 * i + 32))
        elif cmd == 2:
            symbols = struct.unpack_from("<4I", data, at + 8)
        at += size
    symoff, nsyms, stroff, _ = symbols
    table = [struct.unpack_from("<I2BHQ", data, symoff + 16 * i) for i in range(nsyms)]
    defined = [(value, strx) for strx, kind, _, _, value in table if kind & 0x0E == 0x0E and not kind & 0xE0]
    name = b"_pmap_init\0"
    starts = [v for v, strx in defined if data[stroff + strx:stroff + strx + len(name)] == name]
    if len(starts) != 1:
        raise SystemExit(f"_pmap_init: {len(starts)} symbols")
    start = starts[0]
    address, size, offset = next(s for s in sections if s[0] <= start < s[0] + s[1])
    end = min([v for v, _ in defined if v > start] + [address + size])
    return offset + start - address, offset + end - address


data = bytearray(open(sys.argv[1], "rb").read())
begin, end = pmap_init(data)
pattern = b"\xb9" + struct.pack("<I", FLAGS) + b"\xe8"
if data.count(pattern, begin, end) != 1:
    raise SystemExit(f"{data.count(pattern, begin, end)} places in pmap_init, expected 1: left alone")
place = data.index(pattern, begin, end) + 1
data[place] &= ~ZERO & 0xFF
open(sys.argv[2], "wb").write(data)
print(f"file offset {place:#x}: {FLAGS & 0xff:#x} -> {data[place]:#x}")
