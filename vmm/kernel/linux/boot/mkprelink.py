#!/usr/bin/env python3
"""Put drivers of our own into a kernel of macOS 10.15 or older, as kextcache does: mkprelink.py KERNEL OUT [LIST]

Up to 10.15 the kernel is one program with its drivers in __PRELINK_TEXT and their list in __PRELINK_INFO, and it copies each driver to
the address it was linked for. The driver here prints from there, through a pointer in its data, and counts in its data;
more than once, since old kernels let the lines of two processors mix. LIST is a
file with more entries for the list (<dict>...</dict>, drivers without a program).
"""
import pathlib
import struct
import sys

PAGE = 0x1000
LC_SYMTAB, LC_DYSYMTAB, LC_SEGMENT_64 = 2, 0xB, 0x19
MH_KEXT_BUNDLE = 11
LOAD = 0xFFFFFF7F80A00000
NAME = "org.uvm.moved"
LINE = b"UVM-KEXT %d: runs where it was linked for\n\0"
TIMES = 5


def page_up(n):
    return (n + PAGE - 1) & ~(PAGE - 1)


def symbol(data, name):
    pos = 32
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        cmd, size = struct.unpack_from("<2I", data, pos)
        if cmd == LC_SYMTAB:
            symoff, count, stroff, _ = struct.unpack_from("<4I", data, pos + 8)
        pos += size
    for i in range(count):
        strx, kind, _, _, value = struct.unpack_from("<IBBHQ", data, symoff + 16 * i)
        if kind & 0xEE == 0xE and data[stroff + strx : stroff + strx + len(name) + 1] == name + b"\0":
            return value
    raise SystemExit(f"no {name.decode()} in the kernel")


def segment(name, addr, offset, prot):
    return struct.pack("<II16s4Q4I", LC_SEGMENT_64, 72, name, addr, PAGE, offset, PAGE, 7, prot, 0, 0)


def driver(printf):
    text, info = LOAD + PAGE, LOAD + 2 * PAGE
    start, stop, line, pointer, count = text, text + 0x80, text + 0x100, info + 0x200, info + 0x208
    code = b"\x55\x48\x89\xe5\x53\x50\xbb" + struct.pack("<I", TIMES)                        # push %rbp; mov %rsp, %rbp; push %rbx; push %rax; mov $TIMES, %ebx
    again = len(code)
    code += b"\xff\x05" + struct.pack("<i", count - (start + len(code) + 6))            # incl count(%rip)
    code += b"\x8b\x35" + struct.pack("<i", count - (start + len(code) + 6))            # mov count(%rip), %esi
    code += b"\x48\x8b\x3d" + struct.pack("<i", pointer - (start + len(code) + 7))      # mov pointer(%rip), %rdi
    code += b"\x49\xbb" + struct.pack("<Q", printf) + b"\x31\xc0\x41\xff\xd3"           # movabs $printf, %r11; xor %eax, %eax; call *%r11
    code += b"\xff\xcb\x75" + struct.pack("<b", again - len(code) - 4)                  # dec %ebx; jne again
    code += b"\x31\xc0\x59\x5b\x5d\xc3"                                                 # xor %eax, %eax; pop %rcx; pop %rbx; pop %rbp; ret
    commands = [segment(b"__TEXT", text, PAGE, 5), segment(b"__DATA", info, 2 * PAGE, 3), struct.pack("<2I", 0x1B, 24) + bytes(range(16))]
    head = struct.pack("<8I", 0xFEEDFACF, 0x01000007, 3, MH_KEXT_BUNDLE, len(commands), sum(map(len, commands)), 1, 0) + b"".join(commands)
    page = code.ljust(0x80, b"\0") + b"\x31\xc0\xc3".ljust(0x80, b"\0") + LINE
    data = struct.pack("<QiI64s64siQQQQQQ", 0, 1, 0xFFFFFFFF, NAME.encode(), b"1.0", -1, 0, LOAD, 3 * PAGE, PAGE, start, stop)
    data = data.ljust(0x200, b"\0") + struct.pack("<Q", line)
    return head.ljust(PAGE, b"\0") + page.ljust(PAGE, b"\0") + data.ljust(PAGE, b"\0")


def entry(strings, numbers={}, more=""):
    out = "".join(f"<key>{k}</key><string>{v}</string>" for k, v in strings.items())
    return f'<dict>{out}{"".join(f"""<key>{k}</key><integer size="64">{v:#x}</integer>""" for k, v in numbers.items())}{more}</dict>'


LIBRARIES = ("bsd", "iokit", "libkern", "mach")


def library(at):
    """The kernel's libraries that drivers name: a Mach-O file of one page and no kmod_info, as Apple's lists have them."""
    command = struct.pack("<2I", 0x1B, 24) + bytes([at]) * 16
    return (struct.pack("<8I", 0xFEEDFACF, 0x01000007, 3, MH_KEXT_BUNDLE, 1, len(command), 1, 0) + command).ljust(PAGE, b"\0")


def listing(source, more):
    out = "".join(entry({"CFBundleIdentifier": f"com.apple.kpi.{p}", "CFBundleVersion": "99.0", "OSBundleCompatibleVersion": "8.0", "CFBundleExecutable": p,
                         "CFBundlePackageType": "KEXT", "OSBundleRequired": "Root", "_PrelinkBundlePath": f"/System/Library/Extensions/System.kext/PlugIns/{p}.kext"},
                        {"_PrelinkExecutableLoadAddr": LOAD + (3 + i) * PAGE, "_PrelinkExecutableSourceAddr": source + (3 + i) * PAGE,
                         "_PrelinkExecutableSize": PAGE, "_PrelinkKmodInfo": 0}, "<key>OSKernelResource</key><true/>") for i, p in enumerate(LIBRARIES))
    needs = "".join(f"<key>com.apple.kpi.{p}</key><string>8.0</string>" for p in LIBRARIES)
    match = entry({"CFBundleIdentifier": NAME, "IOClass": "IOService", "IOProviderClass": "IOResources", "IOMatchCategory": "UVMMoved"})
    out += entry({"CFBundleIdentifier": NAME, "CFBundleVersion": "1.0", "CFBundleExecutable": "moved", "CFBundlePackageType": "KEXT", "OSBundleRequired": "Root",
                  "_PrelinkBundlePath": "/System/Library/Extensions/moved.kext", "_PrelinkExecutableRelativePath": "Contents/MacOS/moved"},
                 {"_PrelinkExecutableLoadAddr": LOAD, "_PrelinkExecutableSourceAddr": source, "_PrelinkExecutableSize": 3 * PAGE, "_PrelinkKmodInfo": LOAD + 2 * PAGE},
                 f"<key>OSBundleLibraries</key><dict>{needs}</dict><key>IOKitPersonalities</key><dict><key>moved</key>{match}</dict>")
    return f"<dict><key>_PrelinkInfoDictionary</key><array>{out}{more}</array></dict>".encode() + b"\0"


def main():
    data = bytearray(pathlib.Path(sys.argv[1]).read_bytes())
    more = pathlib.Path(sys.argv[3]).read_text() if len(sys.argv) > 3 else ""
    kext = driver(symbol(data, b"_printf")) + b"".join(library(i) for i in range(len(LIBRARIES)))
    pos, at, last = 32, {}, 0
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        cmd, size = struct.unpack_from("<2I", data, pos)
        if cmd == LC_SEGMENT_64:
            name = data[pos + 8 : pos + 24].rstrip(b"\0").decode()
            at[name] = pos
            if name != "__LINKEDIT":
                addr, length = struct.unpack_from("<2Q", data, pos + 24)
                last = max(last, addr + length)
        elif cmd in (LC_SYMTAB, LC_DYSYMTAB):
            at[cmd] = pos
        pos += size
    source, info_at = last, last + len(kext)
    info = listing(source, more)
    link = at["__LINKEDIT"]
    link_off, link_size = struct.unpack_from("<2Q", data, link + 40)
    links = bytes(data[link_off : link_off + link_size])
    text_off, info_off = link_off, link_off + len(kext)
    link_new = info_off + page_up(len(info))
    for name, section, addr, offset, content in (("__PRELINK_TEXT", b"__text", source, text_off, kext), ("__PRELINK_INFO", b"__info", info_at, info_off, info)):
        p = at[name]
        struct.pack_into("<4Q", data, p + 24, addr, page_up(len(content)), offset, page_up(len(content)))
        assert data[p + 72 : p + 72 + len(section)] == section
        struct.pack_into("<2QI", data, p + 72 + 32, addr, len(content), offset)
    for name in at:
        if isinstance(name, str) and struct.unpack_from("<Q", data, at[name] + 32)[0] == 0:
            struct.pack_into("<Q", data, at[name] + 24, info_at + page_up(len(info)))
    struct.pack_into("<Q", data, link + 24, info_at + page_up(len(info)))
    struct.pack_into("<Q", data, link + 40, link_new)
    move = link_new - link_off
    for p, places in ((at[LC_SYMTAB], (8, 16)), (at.get(LC_DYSYMTAB), (32, 40, 48, 56, 64, 72))):
        for place in places if p else ():
            value = struct.unpack_from("<I", data, p + place)[0]
            if value:
                struct.pack_into("<I", data, p + place, value + move)
    pathlib.Path(sys.argv[2]).write_bytes(bytes(data[:link_off]) + kext + info.ljust(page_up(len(info)), b"\0") + links)


if __name__ == "__main__":
    main()
