#!/usr/bin/env python3
# xar.py ARCHIVE: the files in an Apple package or other xar archive, one line each: size, name. With NAME OUT, writes that one.
import bz2, struct, sys, zlib
import xml.etree.ElementTree as xml

f = open(sys.argv[1], 'rb')
magic, head, _, packed, _ = struct.unpack('>4sHHQQ', f.read(24))
if magic != b'xar!':
    sys.exit('xar.py: not a xar archive')
f.seek(head)
toc = xml.fromstring(zlib.decompress(f.read(packed))).find('toc')


def files(node, path=''):
    for e in node.findall('file'):
        name = path + e.findtext('name')
        if (d := e.find('data')) is not None:
            yield name, int(d.findtext('offset')), int(d.findtext('length')), d.find('encoding').get('style')
        yield from files(e, name + '/')


for name, offset, length, style in files(toc):
    if len(sys.argv) == 2:
        print(length, name, style)
    elif name == sys.argv[2]:
        f.seek(head + packed + offset)
        open_ = {'application/x-gzip': zlib.decompressobj, 'application/x-bzip2': bz2.BZ2Decompressor}.get(style, lambda: None)()
        with open(sys.argv[3], 'wb') as out:
            while length:
                d = f.read(min(length, 1 << 24))
                out.write(open_.decompress(d) if open_ else d)
                length -= len(d)
