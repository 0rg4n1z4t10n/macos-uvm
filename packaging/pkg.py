#!/usr/bin/env python3
"""Installer packages: write(root, identifier, version, package) and read(package, folder).

A package is an xar archive with a Distribution (what Installer shows) and one component: a list of the files (Bom), the files themselves (Payload,
a compressed cpio archive) and PackageInfo. Written from the files of a package that macOS's own pkgbuild and productbuild made."""
import gzip
import hashlib
import io
import os
import pathlib
import stat
import struct
import sys
import xml.etree.ElementTree as xml
import zlib

COMPONENT = "component.pkg"
DISTRIBUTION = """<?xml version="1.0" encoding="utf-8" standalone="yes"?>
<installer-gui-script minSpecVersion="1">
    <pkg-ref id="{id}">
        <bundle-version/>
    </pkg-ref>
    <options customize="never" require-scripts="false" hostArchitectures="x86_64,arm64"/>
    <choices-outline>
        <line choice="default">
            <line choice="{id}"/>
        </line>
    </choices-outline>
    <choice id="default"/>
    <choice id="{id}" visible="false">
        <pkg-ref id="{id}"/>
    </choice>
    <pkg-ref id="{id}" version="{version}" onConclusion="none" installKBytes="{kilobytes}" updateKBytes="0">#{component}</pkg-ref>
</installer-gui-script>
"""
INFO = """<?xml version="1.0" encoding="utf-8"?>
<pkg-info overwrite-permissions="true" relocatable="false" identifier="{id}" postinstall-action="none" version="{version}" format-version="2" install-location="/" auth="root">
    <payload numberOfFiles="{files}" installKBytes="{kilobytes}"/>
    <bundle-version/>
    <upgrade-bundle/>
    <update-bundle/>
    <atomic-update-bundle/>
    <strict-identifier/>
    <relocate/>
</pkg-info>
"""
PAGE = 4096


def _table():
    for n in range(256):
        c = n << 24
        for _ in range(8):
            c = (c << 1 ^ 0x04C11DB7 if c & 0x80000000 else c << 1) & 0xFFFFFFFF
        yield c


# zlib's CRC runs over mirrored bits; mirroring its input and output gives the POSIX one that the Bom holds.
MIRROR = bytes(int("{:08b}".format(n)[::-1], 2) for n in range(256))
TABLE = list(_table())


def cksum(data):
    mirrored = zlib.crc32(data.translate(MIRROR), 0xFFFFFFFF) ^ 0xFFFFFFFF
    crc = int("{:032b}".format(mirrored)[::-1], 2)
    size = len(data)
    while size:
        crc = (crc << 8 ^ TABLE[crc >> 24 ^ size & 0xFF]) & 0xFFFFFFFF
        size >>= 8
    return crc ^ 0xFFFFFFFF


def slices(data):
    """(processor, kind, part) of a program."""
    if data[:4] == b"\xca\xfe\xba\xbe":
        for i in range(struct.unpack_from(">I", data, 4)[0]):
            kind, sub, at, size, _ = struct.unpack_from(">5I", data, 8 + 20 * i)
            yield kind, sub & 0xFFFFFF, data[at:at + size]
    elif data[:4] == b"\xcf\xfa\xed\xfe":
        yield (*struct.unpack_from("<2I", data, 4), data)


class File:
    def __init__(self, name, path):
        self.name, self.children = name, []
        facts = path.lstat()
        self.folder, self.time = stat.S_ISDIR(facts.st_mode), int(facts.st_mtime)
        if not self.folder and not stat.S_ISREG(facts.st_mode):
            raise ValueError("%s: only files and folders can go into a package" % path)
        self.mode = (stat.S_IFDIR if self.folder else stat.S_IFREG) | stat.S_IMODE(facts.st_mode)
        self.data = b"" if self.folder else path.read_bytes()


def walk(root):
    """Every file and folder, a folder before what is in it, with the number of its folder."""
    found = []

    def visit(path, name, parent):
        found.append((File(name, path), parent))
        number = len(found)
        if path.is_dir():
            for child in sorted(os.listdir(path)):
                visit(path / child, child, number)

    visit(pathlib.Path(root), ".", 0)
    return found


def bom(files):
    blocks = [b""] * 11

    def block(content):
        blocks.append(content)
        return len(blocks) - 1

    def tree(at, entries, size=PAGE):
        if 12 + 8 * len(entries) > size:
            raise ValueError("%d files: more than one page of the list holds, which this can't write yet" % len(entries))
        blocks[at] = b"tree" + struct.pack(">4IB", 1, at + 1, size, len(entries), 0)
        blocks[at + 1] = (struct.pack(">HHII", 1, len(entries), 0, 0) + b"".join(struct.pack(">II", *entry) for entry in entries)).ljust(size, b"\0")

    paths, sizes, other = [], {}, 0
    for number, (file, parent) in enumerate(files, 1):
        parts = [(kind, sub, len(part), cksum(part)) for kind, sub, part in slices(file.data)]
        for kind, _, size, _ in parts:
            sizes[kind] = sizes.get(kind, 0) + size
        other += 0 if parts else len(file.data)
        kind = 0x200F if len(parts) > 1 else 0x100F if parts else 0x000F
        size = 64 + 32 * sum(f[1] == number for f in files) if file.folder else len(file.data)
        facts = struct.pack(">BBHH4IB", 2 if file.folder else 1, 1, kind, file.mode, 0, 0, file.time, size, 1)
        if file.folder:
            facts += bytes(8)
        else:
            facts += struct.pack(">I", cksum(file.data)) + (struct.pack(">BI", 1, len(parts)) + b"".join(struct.pack(">4I", *part) for part in parts) if parts else b"") + bytes(8)
        paths.append((parent, file.name, block(struct.pack(">II", number, block(facts))), block(struct.pack(">I", parent) + file.name.encode() + b"\0")))
    total = [(0, 0, other, 0)] + [(kind, 0, size, 0) for kind, size in sorted(sizes.items())]
    blocks[1] = struct.pack(">3I", 1, len(files) + 1, len(total)) + b"".join(struct.pack(">4I", *entry) for entry in total)
    tree(2, [(facts, name) for _, _, facts, name in sorted(paths, key=lambda p: (p[0], p[1].encode()))])
    tree(4, [])
    blocks[6] = struct.pack(">IIIB", 1, 7, 0, 0)
    tree(7, [], 128)
    tree(9, [])
    names = {"BomInfo": 1, "Paths": 2, "HLIndex": 4, "VIndex": 6, "Size64": 9}
    names = struct.pack(">I", len(names)) + b"".join(struct.pack(">IB", at, len(name)) + name.encode() for name, at in names.items())
    body, index, at = b"".join(blocks), struct.pack(">I", len(blocks)), 512 + len(names)
    for content in blocks:
        index += struct.pack(">II", at if content else 0, len(content))
        at += len(content)
    index += struct.pack(">I", 2) + bytes(16)
    return (b"BOMStore" + struct.pack(">6I", 1, len(blocks) - 1, 512 + len(names) + len(body), len(index), 512, len(names))).ljust(512, b"\0") + names + body + index


def cpio(files):
    out, names = io.BytesIO(), []

    def entry(number, name, mode=0, links=1, time=0, data=b""):
        facts = "070707%06o%06o%06o%06o%06o%06o%06o%011o%06o%011o" % (0, number, mode, 0, 0, links, 0, time, len(name.encode()) + 1, len(data))
        out.write(facts.encode() + name.encode() + b"\0" + data)

    for number, (file, parent) in enumerate(files, 1):
        names.append(names[parent - 1] + "/" + file.name if parent else ".")
        entry(number, names[-1], file.mode, 2 if file.folder else 1, file.time, file.data)
    entry(0, "TRAILER!!!")
    return out.getvalue().ljust((out.tell() + 511) // 512 * 512, b"\0")


def xar(entries, time):
    """entries: name, or (name, content, whether to compress)."""
    heap, number = bytearray(20), 0

    def files(entries, into):
        nonlocal number
        for name, content, compress in entries:
            number += 1
            file = xml.SubElement(into, "file", id=str(number))
            if isinstance(content, list):
                xml.SubElement(file, "type").text = "directory"
                xml.SubElement(file, "name").text = name
                files(content, file)
                continue
            packed = zlib.compress(content, 9) if compress else content
            data = xml.SubElement(file, "data")
            xml.SubElement(data, "length").text = str(len(packed))
            xml.SubElement(data, "offset").text = str(len(heap))
            xml.SubElement(data, "size").text = str(len(content))
            xml.SubElement(data, "encoding", style="application/x-gzip" if compress else "application/octet-stream")
            xml.SubElement(data, "extracted-checksum", style="sha1").text = hashlib.sha1(content).hexdigest()
            xml.SubElement(data, "archived-checksum", style="sha1").text = hashlib.sha1(packed).hexdigest()
            xml.SubElement(file, "type").text = "file"
            xml.SubElement(file, "name").text = name
            heap.extend(packed)

    top = xml.Element("xar")
    toc = xml.SubElement(top, "toc")
    xml.SubElement(toc, "creation-time").text = time
    checksum = xml.SubElement(toc, "checksum", style="sha1")
    xml.SubElement(checksum, "offset").text, xml.SubElement(checksum, "size").text = "0", "20"
    files(entries, toc)
    listing = b'<?xml version="1.0" encoding="UTF-8"?>\n' + xml.tostring(top)
    packed = zlib.compress(listing, 9)
    heap[:20] = hashlib.sha1(packed).digest()
    return struct.pack(">4sHHQQI", b"xar!", 28, 1, len(packed), len(listing), 1) + packed + bytes(heap)


def write(root, identifier, version, package):
    import time
    files = walk(root)
    facts = {"id": identifier, "version": version, "files": len(files) - 1, "component": COMPONENT, "kilobytes": sum(len(file.data) for file, _ in files) // 1024 + 1}
    component = [("Bom", bom(files), False), ("Payload", gzip.compress(cpio(files), 9, mtime=0), False), ("PackageInfo", INFO.format(**facts).encode(), True)]
    pathlib.Path(package).write_bytes(xar([("Distribution", DISTRIBUTION.format(**facts).encode(), True), (COMPONENT, component, False)],
                                          time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(max(file.time for file, _ in files)))))


def read(package):
    """The parts of a package by name, each checked against its checksum, like component.pkg/Bom."""
    data, found = pathlib.Path(package).read_bytes(), {}
    magic, start, _, packed, _, kind = struct.unpack_from(">4sHHQQI", data)
    listing, heap = data[start:start + packed], start + packed
    if magic != b"xar!" or kind != 1 or hashlib.sha1(listing).digest() != data[heap:heap + 20]:
        raise ValueError("%s: not an installer package, or a damaged one" % package)

    def files(into, folder):
        for file in into.findall("file"):
            name = folder + file.findtext("name")
            if file.findtext("type") == "directory":
                files(file, name + "/")
                continue
            part = file.find("data")
            at = heap + int(part.findtext("offset"))
            content = data[at:at + int(part.findtext("length"))]
            if hashlib.sha1(content).hexdigest() != part.findtext("archived-checksum"):
                raise ValueError("%s: %s is damaged" % (package, name))
            found[name] = zlib.decompress(content) if "gzip" in part.find("encoding").get("style") else content

    files(xml.fromstring(zlib.decompress(listing)).find("toc"), "")
    return found


def payload(packed):
    """name -> (mode, content) of a component's Payload."""
    data, at, found = gzip.decompress(packed), 0, {}
    while True:
        if data[at:at + 6] != b"070707":
            raise ValueError("the Payload isn't a cpio archive at byte %d" % at)
        mode, name, size = int(data[at + 18:at + 24], 8), int(data[at + 59:at + 65], 8), int(data[at + 65:at + 76], 8)
        at += 76
        word = data[at:at + name - 1].decode()
        at += name
        if word == "TRAILER!!!":
            return found
        found[word] = mode, data[at:at + size]
        at += size


def listed(data):
    """name -> (mode, size, checksum) in a Bom."""
    index, at = struct.unpack_from(">I", data, 16)[0], struct.unpack_from(">I", data, 24)[0]

    def block(n):
        start, size = struct.unpack_from(">II", data, index + 4 + 8 * n)
        return data[start:start + size]

    count, at, names = struct.unpack_from(">I", data, at)[0], at + 4, {}
    for _ in range(count):
        number, size = struct.unpack_from(">IB", data, at)
        names[data[at + 5:at + 5 + size].decode()] = number
        at += 5 + size
    page = block(struct.unpack_from(">I", block(names["Paths"]), 8)[0])
    while struct.unpack_from(">H", page)[0] == 0:
        page = block(struct.unpack_from(">I", page, 12)[0])
    found, folders = {}, {0: None}
    while True:
        for i in range(struct.unpack_from(">H", page, 2)[0]):
            facts, name = struct.unpack_from(">II", page, 12 + 8 * i)
            number, facts = struct.unpack(">II", block(facts))
            facts, name = block(facts), block(name)
            parent = folders[struct.unpack_from(">I", name)[0]]
            word = name[4:-1].decode()
            folders[number] = word if parent is None else parent + "/" + word
            mode = struct.unpack_from(">H", facts, 4)[0]
            found[folders[number]] = (mode, 0, 0) if facts[0] == 2 else (mode, struct.unpack_from(">I", facts, 18)[0], struct.unpack_from(">I", facts, 23)[0])
        following = struct.unpack_from(">I", page, 4)[0]
        if not following:
            return found
        page = block(following)


if __name__ == "__main__":
    write(*sys.argv[1:])
