#!/usr/bin/env python3
"""List the kernel's threads in a guest memory dump of a kcboot VM (collection
at its link address, no slide): state, wait event, continuation and a
frame-pointer backtrace, named with the collection's symbols and the KDK
kernel's (moved to the collection's layout segment by segment).
Usage: kthreads.py MEM KC KDK_KERNEL_DWARF OFFSETS_JSON
OFFSETS_JSON holds byte offsets: thread.threads, thread.state,
thread.wait_event, thread.continuation, thread.kernel_stack, pmap.pm_cr3 and
sizeof.thread_kernel_state, as lldb printed them from the KDK."""
import bisect, json, struct, subprocess, sys

BASE = 0xffffff8000000000
mem_path, kc_path, kdk_path, off_path = sys.argv[1:5]
mem = open(mem_path, "rb")
kc = open(kc_path, "rb").read()
kdk = open(kdk_path, "rb").read()
off = json.load(open(off_path))


def commands(buf, at):
    n = struct.unpack_from("<I", buf, at + 16)[0]
    p = at + 32
    for _ in range(n):
        cmd, size = struct.unpack_from("<II", buf, p)
        yield cmd, p, size
        p += size


def segments(buf, at):
    out = {}
    for cmd, p, _ in commands(buf, at):
        if cmd == 0x19:
            out[buf[p + 8:p + 24].split(b"\0")[0].decode()] = struct.unpack_from("<QQ", buf, p + 24)
    return out


syms = []
kernel_off = None
for cmd, p, size in commands(kc, 0):
    if cmd != 0x80000035:
        continue
    fileoff, idoff = struct.unpack_from("<QI", kc, p + 16)
    if kc[p + idoff:p + size].split(b"\0")[0] == b"com.apple.kernel":
        kernel_off = fileoff
    for c2, q, _ in commands(kc, fileoff):
        if c2 == 0x2:
            symoff, nsyms, stroff, _ = struct.unpack_from("<IIII", kc, q + 8)
            for i in range(nsyms):
                strx, typ, _, _, value = struct.unpack_from("<IBBHQ", kc, symoff + 16 * i)
                if typ & 0x0e == 0x0e and value:
                    syms.append((value, kc[stroff + strx:stroff + strx + 200].split(b"\0")[0].decode(errors="replace")))
kseg, cseg = segments(kdk, 0), segments(kc, kernel_off)
private = {}
for line in subprocess.run(["nm", kdk_path], capture_output=True, text=True).stdout.splitlines():
    f = line.split()
    if len(f) != 3:
        continue
    a = int(f[0], 16)
    for s, (v, z) in kseg.items():
        if v <= a < v + z and s in cseg:
            private[f[2]] = cseg[s][0] + a - v
            syms.append((private[f[2]], f[2]))
            break
syms.sort()
keys = [s[0] for s in syms]


def kdk_addr(a):
    for s, (v, z) in cseg.items():
        if v <= a < v + z and s in kseg:
            return kseg[s][0] + a - v
    return None


def name(a):
    i = bisect.bisect_right(keys, a) - 1
    k = kdk_addr(a)
    tag = " [kdk %#x]" % k if k is not None else ""
    if i < 0 or a - syms[i][0] > 0x100000:
        return "%#x%s" % (a, tag)
    return "%#x %s+%#x%s" % (a, syms[i][1], a - syms[i][0], tag)


def phys(pa, n):
    mem.seek(pa)
    b = mem.read(n)
    return b + b"\0" * (n - len(b))


cr3 = None


def translate(va):
    if BASE <= va < BASE + 0x8000000 or cr3 is None:
        return va - BASE
    t = cr3 & ~0xfff
    for level, shift in enumerate((39, 30, 21, 12)):
        e = struct.unpack("<Q", phys(t + ((va >> shift) & 0x1ff) * 8, 8))[0]
        if not e & 1:
            return None
        if level in (1, 2) and e & 0x80:
            return (e & 0x000ffffffffff000 & ~((1 << shift) - 1)) | (va & ((1 << shift) - 1))
        t = e & 0x000ffffffffff000
    return t | (va & 0xfff)


def rd(va, n=8):
    pa = translate(va)
    if pa is None:
        return None
    b = phys(pa, n)
    return struct.unpack("<Q", b)[0] if n == 8 else struct.unpack("<I", b)[0]


cr3 = rd(private["_kernel_pmap_store"] + off["pmap.pm_cr3"])
print("kernel cr3 %#x" % cr3)
kss = rd(private["_kernel_stack_size"])
head = private["_threads"]
print("kernel_stack_size %#x, threads at %#x" % (kss, head))
t = rd(head)
seen = 0
while t and t != head and seen < 2000:
    seen += 1
    state = rd(t + off["thread.state"], 4)
    event = rd(t + off["thread.wait_event"])
    cont = rd(t + off["thread.continuation"])
    stack = rd(t + off["thread.kernel_stack"])
    print("thread %#x state %#x wait_event %s continuation %s stack %#x" % (
        t, state or 0, name(event) if event else "0", name(cont) if cont else "0", stack or 0))
    if stack and not cont:
        iks = stack + kss - off["sizeof.thread_kernel_state"]
        rbp, rip = rd(iks + 16), rd(iks + 56)
        frames = [rip]
        while rbp and len(frames) < 24:
            ret = rd(rbp + 8)
            if not ret:
                break
            frames.append(ret)
            rbp = rd(rbp)
        for f in frames:
            print("    %s" % name(f or 0))
        if event and stack <= event < stack + kss:
            words = [rd(event + 8 * i) for i in range(8)]
            print("  wait event is on its own stack: %s" % " ".join("%#x" % (w or 0) for w in words))
        if "-scan" in sys.argv:
            rsp = rd(iks + 8)
            text = cseg.get("__TEXT_EXEC", (0, 0))
            print("  stack scan from %#x:" % rsp)
            a = rsp
            while rsp and a < stack + kss:
                w = rd(a)
                if w and text[0] <= w < text[0] + text[1]:
                    print("    [%#x] %s" % (a, name(w)))
                a += 8
    t = rd(t + off["thread.threads"])
