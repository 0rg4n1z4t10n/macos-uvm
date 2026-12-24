#!/usr/bin/env python3
"""Wrap our own XNU in a kernel collection (MH_FILESET) without drivers: mkcollection.py KERNEL OUT [PAGES [LIST]]

The kernel keeps its link addresses. After it come the collection's header, a property list without drivers (or the
file LIST), PAGES pages of pointers in Apple's chained form, as kexts have them, and __LINKEDIT. With PAGES comes a
kext too: a header that shares __LINKEDIT, as the headers of Apple's kexts do, and no code.
"""
import pathlib
import random
import struct
import sys
import uuid

PAGE = 0x1000
MH_EXECUTE, MH_KEXT_BUNDLE, MH_FILESET, MH_DYLIB_IN_CACHE = 2, 11, 12, 0x80000000
LC_SYMTAB, LC_UNIXTHREAD, LC_SEGMENT_64, LC_UUID = 2, 5, 0x19, 0x1B
LC_DYLD_CHAINED_FIXUPS, LC_FILESET_ENTRY = 0x80000034, 0x80000035
X86_64_KERNEL_CACHE, START_NONE = 11, 0xFFFF
R, W, X = 1, 2, 4


def page_up(n):
    return (n + PAGE - 1) & ~(PAGE - 1)


def segment(name, addr, size, offset, filesize, prot, sections=()):
    out = struct.pack("<II16s4Q4I", LC_SEGMENT_64, 72 + 80 * len(sections), name.encode(), addr, size, offset, filesize,
                      prot, prot, len(sections), 0)
    for sect, length in sections:
        out += struct.pack("<16s16sQQ8I", sect.encode(), name.encode(), addr, length, offset, *([0] * 7))
    return out


def pointers(pages, limit):
    """Chained pointers to offsets below LIMIT, and for each page the start of its chain."""
    rnd, out, starts = random.Random(1), bytearray(pages * PAGE), []
    for page in range(pages):
        at = sorted(rnd.sample(range(0, PAGE - 8, 9), rnd.randrange(1, 60))) if page % 5 else []
        starts.append(at[0] if at else START_NONE)
        for here, after in zip(at, at[1:] + at[-1:]):
            struct.pack_into("<Q", out, page * PAGE + here, rnd.randrange(limit) | (after - here) << 51)
    return bytes(out), starts


KEXT = "org.uvm.header-only"


def kext(addr, links_at, links_offset, links_size, offset):
    """One page: a Mach-O header and, at 0x800, the kmod_info that the kernel fills in."""
    commands = [
        segment("__TEXT", addr, PAGE, offset, PAGE, R | W),
        segment("__LINKEDIT", links_at, links_size, links_offset, links_size, R),
        struct.pack("<6I", LC_SYMTAB, 24, links_offset, 0, links_offset, 0),
        struct.pack("<II", LC_UUID, 24) + uuid.uuid5(uuid.NAMESPACE_OID, KEXT).bytes,
    ]
    page = struct.pack("<8I", 0xFEEDFACF, 0x01000007, 3, MH_KEXT_BUNDLE, len(commands), sum(map(len, commands)), MH_DYLIB_IN_CACHE, 0)
    page += b"".join(commands)
    info = struct.pack("<QiI64s64siQQQQ", 0, 1, 0, KEXT.encode(), b"1.0", 0, 0, addr, PAGE, PAGE)
    return (page.ljust(0x800, b"\0") + info).ljust(PAGE, b"\0")


def kext_entry(addr):
    strings = {"CFBundleIdentifier": KEXT, "CFBundleVersion": "1.0", "CFBundleExecutable": "header-only",
               "CFBundlePackageType": "KEXT", "_PrelinkBundlePath": "/System/Library/Extensions/header-only.kext"}
    numbers = {"_PrelinkExecutableLoadAddr": addr, "_PrelinkExecutableSourceAddr": addr, "_PrelinkExecutableSize": PAGE,
               "_PrelinkKmodInfo": addr + 0x800}
    out = "".join(f"<key>{k}</key><string>{v}</string>" for k, v in strings.items())
    return f'<dict>{out}{"".join(f"""<key>{k}</key><integer size="64">{v:#018x}</integer>""" for k, v in numbers.items())}</dict>'.encode()


def with_kext(info, addr):
    name = b"<key>_PrelinkInfoDictionary</key>"
    at = info.index(name) + len(name)
    if info.startswith(b"<array/>", at):
        return info[:at] + b"<array>" + kext_entry(addr) + b"</array>" + info[at + 8 :]
    at = info.index(b">", at) + 1
    return info[:at] + kext_entry(addr) + info[at:]


def entry(name, addr, offset):
    name = name.encode() + b"\0"
    name += bytes(-len(name) % 8)
    return struct.pack("<IIQQII", LC_FILESET_ENTRY, 32 + len(name), addr, offset, 32, 0) + name


def main():
    data = bytearray(pathlib.Path(sys.argv[1]).read_bytes())
    magic, cpu, sub, filetype, ncmds, _, flags, _ = struct.unpack_from("<8I", data)
    assert magic == 0xFEEDFACF and filetype == MH_EXECUTE
    struct.pack_into("<I", data, 24, flags | MH_DYLIB_IN_CACHE)
    pos, segs, thread, kernel_uuid = 32, [], b"", b""
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, pos)
        if data[pos + 8 : pos + 18] == b"__LINKEDIT":
            linkedit_at = pos + 24
        if cmd == LC_SYMTAB:
            symtab_at = pos + 8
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
    if len(sys.argv) > 4:
        info = pathlib.Path(sys.argv[4]).read_bytes()
    low = min(s[1] for s in segs)
    image = bytearray(linkedit[1] - low)
    for name, addr, _, offset, filesize in segs:
        if name != "__LINKEDIT":
            image[addr - low : addr - low + filesize] = data[offset : offset + filesize]
    links = bytes(data[linkedit[3] : linkedit[3] + linkedit[4]])

    pages = int(sys.argv[3]) if len(sys.argv) > 3 else 0
    header_at = linkedit[1]
    info_at = header_at + PAGE
    if pages:
        kext_at = info_at + page_up(len(with_kext(info, 0))) + pages * PAGE
        info = with_kext(info, kext_at)
    chained_at = info_at + page_up(len(info))
    links_at = chained_at + (pages + 1) * PAGE if pages else chained_at
    struct.pack_into("<Q", image, linkedit_at + text[1] - low, links_at)
    chained, starts = pointers(pages, len(image))
    fixups = struct.pack("<7I", 0, 28, 0, 0, 0, 1, 0) + struct.pack("<II", 1, 8)
    fixups += struct.pack("<IHHQIH", 22 + 2 * pages, PAGE, X86_64_KERNEL_CACHE, chained_at - header_at, 0, pages)
    fixups += struct.pack(f"<{pages}H", *starts)
    fixups_in_links = (len(links) + 7) & ~7
    links = links.ljust(fixups_in_links, b"\0") + fixups if pages else links
    offsets = [PAGE, PAGE + len(image)]
    chained_offset = offsets[1] + page_up(len(info))
    links_offset = chained_offset + len(chained)
    if pages:
        kext_offset = links_offset
        links_offset += PAGE
        chained += kext(kext_at, links_at, links_offset, page_up(len(links)), kext_offset)
    struct.pack_into("<Q", image, linkedit_at + 16 + text[1] - low, links_offset)
    for at in symtab_at + text[1] - low, symtab_at + 8 + text[1] - low:
        struct.pack_into("<I", image, at, struct.unpack_from("<I", image, at)[0] - linkedit[3] + links_offset)
    commands = [
        segment("__TEXT", header_at, PAGE, 0, PAGE, R),
        segment("__PRELINK_TEXT", low, len(image), offsets[0], len(image), R | W | X, [("__text", len(image))]),
        segment("__PRELINK_INFO", info_at, page_up(len(info)), offsets[1], len(info), R | W, [("__info", len(info))]),
        segment("__LINKEDIT", links_at, page_up(len(links)), links_offset, len(links), R),
        struct.pack("<II", LC_UUID, 24) + kcid.bytes,
        entry("com.apple.kernel", text[1], text[1] - low + offsets[0]),
        thread,
    ]
    if pages:
        commands.insert(3, segment("__REGION0", chained_at, len(chained), chained_offset, len(chained), R | W))
        commands.append(entry(KEXT, kext_at, kext_offset))
        commands.append(struct.pack("<4I", LC_DYLD_CHAINED_FIXUPS, 16, links_offset + fixups_in_links, len(fixups)))
    body = b"".join(commands)
    head = struct.pack("<8I", magic, cpu, sub, MH_FILESET, len(commands), len(body), 0, 0) + body
    assert len(head) <= PAGE
    out = head.ljust(PAGE, b"\0") + image + info.ljust(page_up(len(info)), b"\0") + chained + links
    pathlib.Path(sys.argv[2]).write_bytes(out)


def b64(raw):
    import base64
    return base64.b64encode(raw).decode()


if __name__ == "__main__":
    main()
