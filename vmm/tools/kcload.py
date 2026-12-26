#!/usr/bin/env python3
"""Place a macOS kernel collection (MH_FILESET) the way boot.efi does and check
the result against a capture of guest memory (uvm-vmm UVM_VMM_KDUMP).

Usage: kcload.py KC [CAPTURE_DIR]

Prints the collection's segments, fileset entries, fixup format and the
kernel's entry point; with a capture, takes boot.efi's slide from boot_args,
lays the segments out at phys = vmaddr - KERNEL_BASE + slide, applies the
chained fixups and compares every page with the capture."""
import os, struct, sys

KERNEL_BASE = 0xffffff8000000000
LC_SEGMENT_64, LC_UNIXTHREAD, LC_FILESET_ENTRY, LC_DYLD_CHAINED_FIXUPS = 0x19, 0x5, 0x80000035, 0x80000034

kc = open(sys.argv[1], "rb").read()
magic, cpu, sub, ftype, ncmds, sizeofcmds, flags, _ = struct.unpack_from("<IiiIIIII", kc, 0)
assert magic == 0xfeedfacf, hex(magic)
print("KC: filetype %d, %d load commands, %d bytes" % (ftype, ncmds, len(kc)))

def commands(buf, off):
    n = struct.unpack_from("<I", buf, off + 16)[0]
    p = off + 32
    for _ in range(n):
        cmd, size = struct.unpack_from("<II", buf, p)
        yield cmd, p, size
        p += size

segs, entries, fixups = [], [], None
for cmd, p, size in commands(kc, 0):
    if cmd == LC_SEGMENT_64:
        name = kc[p + 8:p + 24].split(b"\0")[0].decode()
        vmaddr, vmsize, fileoff, filesize = struct.unpack_from("<QQQQ", kc, p + 24)
        segs.append((name, vmaddr, vmsize, fileoff, filesize))
    elif cmd == LC_FILESET_ENTRY:
        vmaddr, fileoff, idoff = struct.unpack_from("<QQI", kc, p + 8)
        entries.append((kc[p + idoff:p + size].split(b"\0")[0].decode(), vmaddr, fileoff))
    elif cmd == LC_DYLD_CHAINED_FIXUPS:
        fixups = struct.unpack_from("<II", kc, p + 8)

print("segments:")
for s in segs:
    print("  %-16s vm %#x+%#x file %#x+%#x" % s)
print("%d fileset entries; first: %s" % (len(entries), ", ".join(e[0] for e in entries[:4])))
text = next(s for s in segs if s[0] == "__TEXT")
lowest = min(s[1] for s in segs if s[2])
highest = max(s[1] + s[2] for s in segs)
print("vm range %#x-%#x (%d MB), __TEXT at %#x" % (lowest, highest, (highest - lowest) >> 20, text[1]))

kernel = next(e for e in entries if e[0] == "com.apple.kernel")
entry = None
for cmd, p, size in commands(kc, kernel[2]):
    if cmd == LC_UNIXTHREAD:
        flavor, count = struct.unpack_from("<II", kc, p + 8)
        entry = struct.unpack_from("<Q", kc, p + 16 + 16 * 8)[0]
print("kernel: header vm %#x file %#x, LC_UNIXTHREAD rip %#x" % (kernel[1], kernel[2], entry or 0))
for cmd, p, size in commands(kc, kernel[2]):
    if cmd == LC_SEGMENT_64:
        sname = kc[p + 8:p + 24].split(b"\0")[0].decode()
        nsect = struct.unpack_from("<I", kc, p + 64)[0]
        for k in range(nsect):
            q = p + 72 + 80 * k
            sect = kc[q:q + 16].split(b"\0")[0].decode()
            addr, ssize = struct.unpack_from("<QQ", kc, q + 32)
            if sname in ("__HIB", "__TEXT_EXEC") and k < 6:
                print("  kernel %s,%s vm %#x size %#x" % (sname, sect, addr, ssize))

def chained_fixups():
    dataoff, datasize = fixups
    hdr = struct.unpack_from("<7I", kc, dataoff)
    starts = dataoff + hdr[1]
    nseg = struct.unpack_from("<I", kc, starts)[0]
    for i in range(nseg):
        o = struct.unpack_from("<I", kc, starts + 4 + 4 * i)[0]
        if not o:
            continue
        si = starts + o
        size, page_size, fmt, seg_off, max_valid, page_count = struct.unpack_from("<IHHQIH", kc, si)
        pages = struct.unpack_from("<%dH" % page_count, kc, si + 22)
        yield fmt, seg_off, page_size, pages

if fixups is None:
    print("no chained fixups")
    sys.exit(0)
formats = {}
for fmt, seg_off, page_size, pages in chained_fixups():
    formats[fmt] = formats.get(fmt, 0) + sum(1 for p in pages if p != 0xffff)
print("fixup chains: %s (pointer format: pages with a chain)" % formats)
if len(sys.argv) < 3:
    sys.exit(0)

d = sys.argv[2]
regs = dict((l.split()[0], int(l.split()[1], 16)) for l in open(os.path.join(d, "regs")) if not l.startswith("seg"))
mem = open(os.path.join(d, "mem"), "rb")
mem.seek(regs["rdi"] & 0xffffffff + 0)
ba = mem.read(4096)
kslide = struct.unpack_from("<I", ba, 8 + 1024 + 16 + 24 + 24 + 8 + 4)[0]
kaddr = struct.unpack_from("<I", ba, 8 + 1024 + 16 + 24 + 8)[0]
print("capture: kslide %#x kaddr %#x rip %#x" % (kslide, kaddr, regs["rip"]))
base = lowest
img = bytearray(highest - base)
for name, vmaddr, vmsize, fileoff, filesize in segs:
    img[vmaddr - base:vmaddr - base + filesize] = kc[fileoff:fileoff + filesize]
mh_vm = text[1]
slid_mh = mh_vm + kslide
n = 0
for fmt, seg_off, page_size, pages in chained_fixups():
    for pi, start in enumerate(pages):
        if start == 0xffff:
            continue
        assert not start & 0x8000, "multiple chain starts per page"
        loc = ((mh_vm + seg_off) & 0xffffffffffffffff) + pi * page_size + start - base
        while True:
            raw = struct.unpack_from("<Q", img, loc)[0]
            target = raw & 0x3fffffff
            level = (raw >> 30) & 3
            nxt = (raw >> 51) & 0xfff
            assert level == 0 and not raw >> 63, "fixup to another collection or authenticated: %#x" % raw
            struct.pack_into("<Q", img, loc, slid_mh + target)
            n += 1
            if not nxt:
                break
            loc += nxt * (1 if fmt == 11 else 4)
print("applied %d fixups" % n)
phys0 = base - KERNEL_BASE + kslide
same = diff = 0
first = []
for off in range(0, len(img), 4096):
    mem.seek(phys0 + off)
    got = mem.read(4096)
    want = bytes(img[off:off + 4096])
    got = got + bytes(len(want) - len(got))
    if got == want:
        same += 1
    else:
        diff += 1
        if len(first) < 12:
            seg = next((s[0] for s in segs if s[1] <= base + off < s[1] + s[2]), "?")
            nb = sum(1 for a, b in zip(got, want) if a != b)
            first.append("  page vm %#x (%s): %d bytes differ" % (base + off, seg, nb))
print("pages at phys %#x: %d identical, %d differ" % (phys0, same, diff))
stats = {}
for off in range(0, len(img), 4096):
    mem.seek(phys0 + off)
    got = mem.read(4096)
    want = bytes(img[off:off + 4096])
    if got == want:
        continue
    seg = next((s[0] for s in segs if s[1] <= base + off < s[1] + s[2]), "?")
    st = stats.setdefault(seg if not seg.startswith("__REGION") else "__REGION*", [0, 0, 0, 0])
    st[0] += 1
    for w in range(0, 4096, 4):
        a = struct.unpack_from("<I", got, w)[0]; b = struct.unpack_from("<I", want, w)[0]
        if a == b:
            continue
        if (a - b) & 0xffffffff == kslide:
            st[1] += 1
        elif a == 0:
            st[2] += 1
        else:
            st[3] += 1
for k, v in stats.items():
    print("  %-14s %5d pages differ: %d words off by the slide, %d zero in the capture, %d other" % (k, *v))
print("\n".join(first))
print("entry at phys %#x (capture's rip %#x)" % ((entry or 0) - KERNEL_BASE + kslide, regs["rip"]))
