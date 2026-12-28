#!/usr/bin/env python3
"""names.py KERNEL [LOG]: puts names to the kernel addresses in LOG's lines, as in what the VMM says when a VM ends or
in a panic. KERNEL is recovery's boot.kc or a kernel of ours; drivers' addresses get the driver's name."""
import bisect, re, struct, sys

data = open(sys.argv[1], 'rb').read()
names, drivers = [], []


def commands(at):
    ncmds = struct.unpack_from('<I', data, at + 16)[0]
    p = at + 32
    for _ in range(ncmds):
        cmd, size = struct.unpack_from('<II', data, p)
        yield cmd, p
        p += size


for cmd, p in commands(0):
    if cmd == 2:
        symbols, count, strings, _ = struct.unpack_from('<IIII', data, p + 8)
        for i in range(count):
            name, kind, _, _, value = struct.unpack_from('<IBBHQ', data, symbols + 16 * i)
            if value and not kind & 0xe0 and kind & 0xe == 0xe:
                end = data.index(b'\0', strings + name)
                names.append((value, data[strings + name:end].decode()))
    elif cmd == 0x19 and data[p + 8:p + 24].rstrip(b'\0') == b'__PRELINK_INFO':
        offset, size = struct.unpack_from('<QQ', data, p + 40)
        text = data[offset:offset + size].rstrip(b'\0')
        ids = re.findall(rb'<key>CFBundleIdentifier</key>\s*<string[^>]*>([^<]*)<.*?_PrelinkExecutableLoadAddr</key>\s*<integer[^>]*>(0x[0-9a-f]+)<.*?_PrelinkExecutableSize</key>\s*<integer[^>]*>(0x[0-9a-f]+)<', text, re.S)
        drivers += [(int(a, 16), int(a, 16) + int(n, 16), i.decode()) for i, a, n in ids]
names.sort()
drivers.sort()


def named(match):
    a = int(match[0], 16)
    d = bisect.bisect_right(drivers, (a, 1 << 64)) - 1
    if d >= 0 and a < drivers[d][1]:
        return f'{match[0]} ({drivers[d][2]}+{a - drivers[d][0]:#x})'
    i = bisect.bisect_right(names, (a, '\x7f')) - 1
    return f'{match[0]} ({names[i][1]}+{a - names[i][0]:#x})' if i >= 0 and a - names[i][0] < 1 << 16 else match[0]


print(f'{len(names)} names, {len(drivers)} drivers', file=sys.stderr)
for line in open(sys.argv[2], errors='replace') if len(sys.argv) > 2 else sys.stdin:
    print(re.sub(r'0xffffff[0-9a-f]{10}\b', named, line.rstrip('\n')))
