#!/usr/bin/env python3
"""Is a kernel in guest memory as it should be? kcload_check.py KERNEL MEMORY REGISTERS [CHANGES]

KERNEL is the file given to kcload, MEMORY and REGISTERS what kcload made of it with UVM_VMM_TRIM off, CHANGES the most
bytes that may differ from the file, all inside pmap_init (0). Prints what it found and ends with 1 if something is wrong.
"""
import mmap, struct, sys
import xml.etree.ElementTree as ET

BASE = 0xFFFFFF8000000000
wrong = 0


def check(ok, what):
    global wrong
    wrong += not ok
    print(("ok     " if ok else "WRONG  ") + what)


def commands(m, h):
    at = h + 32
    for _ in range(struct.unpack_from("<I", m, h + 16)[0]):
        cmd, size = struct.unpack_from("<2I", m, at)
        yield cmd, at
        at += size


def name(b):
    return b.split(b"\0")[0].decode("latin1")


def segments(m, h):
    return [(name(m[at + 8:at + 24]), *struct.unpack_from("<4Q", m, at + 24)) for cmd, at in commands(m, h) if cmd == 0x19]


kernel, memory, registers = sys.argv[1:4]
most = int(sys.argv[4]) if len(sys.argv) > 4 else 0
with open(kernel, "rb") as f:
    k = f.read()
with open(memory, "rb") as f:
    mem = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
with open(registers) as f:
    regs = {l.split()[0]: int(l.split()[1], 16) for l in f if l.split()[0] in ("rip", "rax", "cr0")}

fileset = struct.unpack_from("<I", k, 12)[0] == 12
header = 0
if fileset:
    for cmd, at in commands(k, 0):
        if cmd == 0x80000035:
            offset, n = struct.unpack_from("<QI", k, at + 16)
            if name(k[at + n:at + n + 64]) == "com.apple.kernel":
                header = offset
symbols = {}
for cmd, at in commands(k, header):
    if cmd == 2:
        so, count, st, size = struct.unpack_from("<4I", k, at + 8)
        for i in range(count):
            x, t, _, _, v = struct.unpack_from("<IBBHQ", k, so + 16 * i)
            if t & 0xEE == 0xE and x < size:
                symbols[k[st + x:k.index(b"\0", st + x)].decode("latin1")] = v
pmap = symbols.get("_pmap_init", 0)
pmap_end = min([v for v in symbols.values() if v > pmap], default=0)

# __CTF has contents but no memory.
segs, changed = [s for s in segments(k, 0) if s[2]], []
for s, va, vs, fo, fs in segs:
    here = mem[va - BASE:va - BASE + vs]
    want = k[fo:fo + fs] + bytes(vs - fs)
    if here != want:
        changed += [va + i for i in range(vs) if here[i] != want[i]]
check(all(pmap <= a < pmap_end for a in changed) and len(changed) <= most, "%d segments as in the file, %d bytes changed%s" % (len(segs), len(changed), " in pmap_init" if changed else ""))
top = max(va + vs for _, va, vs, _, _ in segs)
low = min(va for _, va, vs, _, _ in segs)
overlap = [(a[0], b[0]) for a in segs for b in segs if a[0] < b[0] and a[1] < b[1] + b[2] and b[1] < a[1] + a[2]]
check(not overlap, "no segments overlap" + (": %s" % overlap if overlap else ""))

start = symbols.get("_pstart", symbols.get("__start", 0))
check(start != 0 and regs["rip"] == start - BASE, "starts at _pstart, %#x" % regs["rip"])
check(regs["cr0"] == 0x21, "in 32-bit mode without paging")
ba = regs["rax"]
revision, version, mode = struct.unpack_from("<HHB", mem, ba)
line = name(mem[ba + 8:ba + 1032])
mm, mmsize, dsize = struct.unpack_from("<3I", mem, ba + 1032)
dt, dtlen, kaddr, ksize = struct.unpack_from("<4I", mem, ba + 1032 + 16 + 24)
slide, = struct.unpack_from("<I", mem, ba + 1108)
hdrs, = struct.unpack_from("<Q", mem, ba + 1256)
check(version == 2 and mode == 64 and revision == fileset, "boot_args version %d.%d, arguments %r" % (version, revision, line))
check(slide == 0 and hdrs == (next(va for s, va, *_ in segs if s == "__TEXT") if fileset else 0), "no slide, collection's address %#x" % hdrs)
check(kaddr == low - BASE and top - BASE <= ba and dt + dtlen <= kaddr + ksize, "hand-over after the kernel: kernel up to %#x, boot_args %#x, all up to %#x" % (top - BASE, ba, kaddr + ksize))

ranges = [struct.unpack_from("<2I4Q", mem, mm + dsize * i) for i in range(mmsize // dsize)]
at, gap = 0, False
for t, _, phys, virt, pages, attr in ranges:
    gap |= phys < at
    at = phys + pages * 4096
    if t in (5, 6):
        check(attr >> 63 == 1 and virt == BASE | phys, "runtime memory at %#x has its address and attribute" % phys)
check(not gap and any(t == 2 and phys == kaddr for t, _, phys, *_ in ranges), "%d memory ranges in order, the kernel's among them" % len(ranges))


def node(at, path, out):
    props, children = struct.unpack_from("<2I", mem, at)
    at += 8
    mine = {}
    for _ in range(props):
        key, (length,) = name(mem[at:at + 32]), struct.unpack_from("<I", mem, at + 32)
        mine[key] = mem[at + 36:at + 36 + length]
        at += 36 + (length + 3 & ~3)
    path += "/" + name(mine.get("name", b"?"))
    out[path] = mine
    for _ in range(children):
        at = node(at, path, out)
    return at


tree = {}
check(node(dt, "", tree) == dt + dtlen, "device tree of %d nodes" % len(tree))
get = lambda end, key: next((p.get(key) for n, p in tree.items() if n.endswith(end)), None)
check(len(get("/platform", "system-id") or b"") == 16 and (get("/chosen", "root-matching") or get("/chosen", "boot-uuid")), "it has the machine's ID and names the root disk")

info = b"" if fileset else next((k[fo:fo + fs] for s, _, _, fo, fs in segs if s == "__PRELINK_INFO"), b"").rstrip(b"\0")
if info:
    text = next((va, vs) for s, va, vs, *_ in segs if s == "__PRELINK_TEXT")
    listing = ET.fromstring(info)
    numbers = {e.get("ID"): e.text for e in listing.iter("integer") if e.get("ID")}
    kexts = moved = bad = 0
    for kext in listing.iter("dict"):
        number = {}
        for key, value in zip(kext, list(kext)[1:]):
            if key.tag == "key" and value.tag == "integer":
                number[key.text] = int(value.text or numbers[value.get("IDREF")], 0)
        source, load, size = (number.get("_PrelinkExecutable" + x) for x in ("SourceAddr", "LoadAddr", "Size"))
        if not source or not size:
            continue
        kexts += 1
        moved += source != load
        ok = text[0] <= source and source + size <= text[0] + text[1] and mem[source - BASE:source - BASE + 4] == b"\xcf\xfa\xed\xfe"
        bad += not ok
    check(kexts > 0 and bad == 0, "%d drivers with a program where the list says, %d of them to be moved by the kernel" % (kexts, moved))
print("result:", "WRONG" if wrong else "good")
sys.exit(wrong != 0)
