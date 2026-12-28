#!/usr/bin/env python3
# payload.py PAYLOAD LIST: the names in an Apple package's Payload (cpio in gzip or in xz pieces, "pbzx"), one line each: mode, size, name. Prints a sum.
import collections, gzip, lzma, struct, sys


def pieces(f):
    head = f.read(4)
    if head != b'pbzx':
        f.seek(0)
        with gzip.open(f) as g:
            while d := g.read(1 << 22):
                yield d
        return
    f.read(8)
    while len(h := f.read(16)) == 16:
        d = f.read(struct.unpack('>QQ', h)[1])
        yield lzma.decompress(d) if d[:6] == b'\xfd7zXZ\0' else d


class Stream:
    def __init__(self, parts):
        self.parts, self.have, self.at = parts, b'', 0

    def take(self, n, keep=True):
        out = []
        while n:
            if self.at == len(self.have):
                self.have, self.at = next(self.parts, b''), 0
                if not self.have:
                    break
            d = min(n, len(self.have) - self.at)
            if keep:
                out.append(self.have[self.at:self.at + d])
            self.at += d
            n -= d
        return b''.join(out)


s, sizes, count = Stream(pieces(open(sys.argv[1], 'rb'))), collections.Counter(), 0
with open(sys.argv[2], 'w') as out:
    while (h := s.take(76))[:6] == b'070707':
        mode, name, size = int(h[18:24], 8), int(h[59:65], 8), int(h[65:76], 8)
        name = s.take(name)[:-1].decode('utf-8', 'replace').removeprefix('./')
        if name == 'TRAILER!!!':
            break
        s.take(size, keep=False)
        out.write(f'{mode:06o} {size} {name}\n')
        sizes['/'.join(name.split('/')[:3])] += size
        count += 1
print(f'{count} names, {sum(sizes.values()) >> 20} MB:', ', '.join(f'{k} {v >> 20}' for k, v in sizes.most_common(14)))
