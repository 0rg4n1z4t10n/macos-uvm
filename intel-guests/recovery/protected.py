#!/usr/bin/env python3
"""protected.py DISK: which programs in a disk of an Intel macOS are encrypted by Apple (SG_PROTECTED_VERSION_1), by the
names in their signatures. And whether it has a cache of the shared libraries. Only looks: nothing is decrypted."""
import mmap, re, struct, sys

with open(sys.argv[1], 'rb') as f:
    data = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)


def name(at):
    magic, _, count = struct.unpack_from('>III', data, at)
    if at + 4096 > len(data) or magic != 0xfade0cc0 or count > 100:
        return '(no name)'
    for i in range(count):
        kind, offset = struct.unpack_from('>II', data, at + 12 + 8 * i)
        if kind == 0 and at + offset + 24 <= len(data):
            start = at + offset + struct.unpack_from('>I', data, at + offset + 20)[0]
            return data[start:data.find(b'\0', start)].decode(errors='replace')
    return '(no name)'


programs, found = 0, set()
for magic, header, segment, sections in (b'\xcf\xfa\xed\xfe\x07\x00\x00\x01', 32, 0x19, 68), (b'\xce\xfa\xed\xfe\x07\x00\x00\x00', 28, 1, 52):
    at = data.find(magic)
    while at >= 0:
        kind, count, size = struct.unpack_from('<III', data, at + 12)
        p, locked, signature = at + header, False, None
        if 0 < kind < 12 and count < 1000 and p + size <= len(data):
            programs += 1
            for _ in range(count):
                if p + 8 > at + header + size:
                    break
                cmd, length = struct.unpack_from('<II', data, p)
                if length < 8 or p + length > at + header + size:
                    break
                if cmd == segment and struct.unpack_from('<I', data, p + sections)[0] & 8:
                    locked = True
                if cmd == 0x1d:
                    signature = at + struct.unpack_from('<I', data, p + 8)[0]
                p += length
            if locked:
                found.add((name(signature) if signature and signature + 12 < len(data) else '(no name)', 64 if segment == 0x19 else 32))
        at = data.find(magic, at + header)
print(f'{programs} programs, {len(found)} encrypted')
for n, bits in sorted(found):
    print(f'  {n} ({bits} bit)')

for kind in b'x86_64h', b'x86_64', b'i386':
    at = data.find(b'dyld_v1' + kind.rjust(8) + b'\0')
    while at >= 0 and at % 4096:
        at = data.find(b'dyld_v1' + kind.rjust(8) + b'\0', at + 1)
    if at >= 0:
        print('library cache for %s at %#x' % (kind.decode(), at))
print('files named dyld_shared_cache:', len(re.findall(re.escape('dyld_shared_cache'.encode('utf-16-be')), data)))
