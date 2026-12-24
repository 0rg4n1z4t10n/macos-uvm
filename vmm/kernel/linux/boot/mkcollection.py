#!/usr/bin/env python3
"""Wrap our own XNU in a kernel collection (MH_FILESET) without drivers: mkcollection.py KERNEL OUT

The kernel keeps its link addresses. After it come the collection's header and a property list without drivers.
"""
import pathlib
import struct
import sys
import uuid

PAGE = 0x1000
MH_EXECUTE, MH_FILESET, MH_DYLIB_IN_CACHE = 2, 12, 0x80000000
LC_SEGMENT_64, LC_UNIXTHREAD, LC_UUID, LC_FILESET_ENTRY = 0x19, 5, 0x1B, 0x80000035
R, W, X = 1, 2, 4


def page_up(n):
    return (n + PAGE - 1) & ~(PAGE - 1)


def segment(name, addr, size, offset, filesize, prot, sections=()):
    out = struct.pack("<II16s4Q4I", LC_SEGMENT_64, 72 + 80 * len(sections), name.encode(), addr, size, offset, filesize,
                      prot, prot, len(sections), 0)
    for sect, length in sections:
        out += struct.pack("<16s16sQQ8I", sect.encode(), name.encode(), addr, length, offset, *([0] * 7))
    return out


def main():
    data = bytearray(pathlib.Path(sys.argv[1]).read_bytes())
    magic, cpu, sub, filetype, ncmds, _, flags, _ = struct.unpack_from("<8I", data)
    assert magic == 0xFEEDFACF and filetype == MH_EXECUTE
    struct.pack_into("<I", data, 24, flags | MH_DYLIB_IN_CACHE)
    pos, segs, thread, kernel_uuid = 32, [], b"", b""
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, pos)
        if cmd == LC_SEGMENT_64:
            segs.append((data[pos + 8 : pos + 24].rstrip(b"\0").decode(), *struct.unpack_from("<4Q", data, pos + 24)))
        elif cmd == LC_UNIXTHREAD:
            thread = bytes(data[pos : pos + size])
        elif cmd == LC_UUID:
            kernel_uuid = bytes(data[pos + 8 : pos + 24])
        pos += size
    segs = [s for s in segs if s[2]]
    text = next(s for s in segs if s[0] == "__TEXT")
    linkedit = next(s for s in segs if s[0] == "__LINKEDIT")
    assert linkedit == max(segs, key=lambda s: s[1])

    kcid = uuid.uuid5(uuid.NAMESPACE_OID, kernel_uuid.hex())
    info = f"<dict><key>_PrelinkInfoDictionary</key><array/><key>_PrelinkKCID</key><data>{b64(kcid.bytes)}</data></dict>".encode() + b"\0"
    low = min(s[1] for s in segs)
    image = bytearray(linkedit[1] - low)
    for name, addr, _, offset, filesize in segs:
        if name != "__LINKEDIT":
            image[addr - low : addr - low + filesize] = data[offset : offset + filesize]
    links = bytes(data[linkedit[3] : linkedit[3] + linkedit[4]])

    header_at = linkedit[1] + page_up(linkedit[2])
    info_at = header_at + PAGE
    offsets = [PAGE, PAGE + len(image)]
    info_offset = page_up(offsets[1] + len(links))
    entry = b"com.apple.kernel\0"
    entry += bytes(-len(entry) % 8)
    commands = [
        segment("__TEXT", header_at, PAGE, 0, PAGE, R),
        segment("__PRELINK_TEXT", low, len(image), offsets[0], len(image), R | W | X, [("__text", len(image))]),
        segment("__PRELINK_INFO", info_at, page_up(len(info)), info_offset, len(info), R | W, [("__info", len(info))]),
        segment("__LINKEDIT", linkedit[1], linkedit[2], offsets[1], len(links), R),
        struct.pack("<II", LC_UUID, 24) + kcid.bytes,
        struct.pack("<IIQQII", LC_FILESET_ENTRY, 32 + len(entry), text[1], text[1] - low + offsets[0], 32, 0) + entry,
        thread,
    ]
    body = b"".join(commands)
    out = bytearray(info_offset + page_up(len(info)))
    out[: 32 + len(body)] = struct.pack("<8I", magic, cpu, sub, MH_FILESET, len(commands), len(body), 0, 0) + body
    out[offsets[0] : offsets[0] + len(image)] = image
    out[offsets[1] : offsets[1] + len(links)] = links
    out[info_offset : info_offset + len(info)] = info
    pathlib.Path(sys.argv[2]).write_bytes(out)


def b64(raw):
    import base64
    return base64.b64encode(raw).decode()


if __name__ == "__main__":
    main()
