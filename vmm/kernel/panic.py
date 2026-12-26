#!/usr/bin/env python3
"""What a crashed guest left in its memory: panic.py MEM KC [ADDR]...
MEM is a copy of the guest's memory, KC the collection it ran at its link address. Prints the panic texts with a name for each kernel
address, then a name for each ADDR."""
import bisect, mmap, re, struct, sys

mem = open(sys.argv[1], "rb")
mem = mmap.mmap(mem.fileno(), 0, access=mmap.ACCESS_READ)
kc = open(sys.argv[2], "rb").read()
symbols = []


def commands(at):
    lc = at + 32
    for _ in range(struct.unpack_from("<I", kc, at + 16)[0]):
        cmd, size = struct.unpack_from("<2I", kc, lc)
        yield cmd, lc
        lc += size


for cmd, lc in commands(0):
    if cmd != 0x80000035:
        continue
    header, name = struct.unpack_from("<QI", kc, lc + 16)
    name = kc[lc + name:kc.index(b"\0", lc + name)].decode()
    for cmd, at in commands(header):
        if cmd == 2:
            symoff, count, stroff, _ = struct.unpack_from("<4I", kc, at + 8)
            for i in range(count):
                strx, kind, _, _, value = struct.unpack_from("<I2BHQ", kc, symoff + 16 * i)
                if kind & 0xee == 0xe:
                    symbols.append((value, name + ":" + kc[stroff + strx:kc.index(b"\0", stroff + strx)].decode("ascii", "replace")))
symbols.sort()


def named(address):
    i = bisect.bisect_right(symbols, (address, "\x7f")) - 1
    return "%s+%#x" % (symbols[i][1], address - symbols[i][0]) if i >= 0 and address - symbols[i][0] < 0x100000 else "?"


seen = set()
for found in re.finditer(rb"panic\(cpu \d+ caller|Backtrace \(CPU|Debugger message: ", mem):
    text = re.match(rb"[\t\n\r -~]{0,6000}", mem[found.start():found.start() + 6000]).group().decode()
    for line in text.splitlines()[:60]:
        if line.strip() and line not in seen:
            seen.add(line)
            names = [named(int(a, 16)) for a in re.findall(r"0xffffff80[0-9a-f]{8}", line)]
            print(line[:200], "|", ", ".join(n for n in names if n != "?"))
for address in sys.argv[3:]:
    print(address, named(int(address, 16)))
