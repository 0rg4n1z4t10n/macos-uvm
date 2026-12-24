#!/usr/bin/env python3
"""Read a guest profile written by uvm-vmm-core with UVM_VMM_PROF=FILE.

  kprof.py FILE [--kdk KDK_DIR] [--sym NAME=NMLIST[,MACHO]]... [--t0 EPOCH]
           [--slice 0.25] [--from S] [--to S] [--vcpu N] [--top N]
           [--folded OUT] [--images] [--spans MS]

Prints a timeline (vCPU 0 and all vCPUs: idle / in guest / in the VMM, and the
top functions of each slice), then for --from..--to the top functions by self
and by total time, self time per kernel image, and the exits by cause with the
time the VMM took to handle them. --folded writes stacks for flame graphs, in
microseconds. --spans MS lists every function that ran for at least MS, callees included, by when it was first
seen, with when it was last seen: the rest of the time in between it waited or wasn't running. Percentages are of one vCPU's time, so "all" can exceed 100 %.

Times are seconds since the VMM started, or since --t0 (an epoch, or @FILE
holding one) to line up with logs stamped by ci/ts.py from UVM_T0.

Symbols. The VMM finds the kernel collection in guest memory, so an address
always gets at least its kext's name (a kext + offset, by 4 KB, without symbols). Function names come from
  --kdk DIR      a Kernel Debug Kit: kernel and kexts are matched by bundle id,
                 and used only if their UUID is the guest's (--any-uuid: always)
  --sym NAME=NMLIST[,MACHO]
                 `nm -n` output for the image NAME (a bundle id, its last part,
                 or "kernel"); with the Mach-O it was made from, addresses are
                 mapped section by section, else by their distance from the
                 image's start
  --slide HEX    where the VMM found no image: add this to link addresses
Time in functions without a frame pointer (XNU omits it in leaf functions) is
given to the right caller only if the Mach-O is there to look at the code. A
function that an interrupt stopped is missing between hndl_allintrs and its
caller: the frame pointers don't lead to it.

FILE, little endian. A header:
  char magic[8] "UVMPROF1"; u32 size, version, interval_us, slice_ms;
  u64 epoch_ns (wall clock at time 0), host_tsc (at time 0), tsc_hz, 0, 0
then records { u32 type, len; u8 data[len] }, times in ns:
  1 sample: u64 t, tick, guest_tsc, rip, cr3, rsp; u32 weight; u16 reason;
            u8 vcpu, kind, flags, nframes, nstack, 0[5];
            u64 frames[nframes], stack[nstack] (from rsp up)
            It stands for `weight` ticks from time `tick` on. kind: 0 the ticks
            hit the guest, 1 the VMM handling an exit at rip, 2 a halted vCPU.
            flags: 1 long mode, 2 user mode. reason: the VMX exit reason.
  2 slice:  u64 t0, t1; u32 vcpu, n; n * { u32 kind, write; u64 key, count, ns }
            kind: 0 in hv_vcpu_run, 1 handling exit reason `key`, 2 I/O port,
            3 MMIO address, 4 RDMSR, 5 WRMSR, 6 CPUID leaf, 7 first touch of
            RAM, 8 other, 9 taking samples, 10 MMIO page. 2 to 10 except 9
            break down what kind 1 counts.
  3 image:  u64 t, addr; u32 filetype, namelen, hdrlen, 0; char name[]; Mach-O
            header and load commands[]. A collection (filetype 12, no name) is
            followed by its entries. A later one for the same addr replaces it.
  4 end:    u64 t, ticks, kicks, dropped (ticks)
"""
import argparse, bisect, collections, gzip, json, os, plistlib, re, shutil, struct, subprocess, sys

KERNEL_LO, KERNEL_HI = 0xffffff7f80000000, 0xffffff8080000000
GUEST, VMM, IDLE = 0, 1, 2
HLT = 12
REASONS = {0: "exception/NMI", 1: "host interrupt", 2: "triple fault", 7: "interrupt window", 8: "NMI window",
           10: "CPUID", 12: "HLT", 14: "INVLPG", 28: "CR access", 29: "MOV DR", 30: "I/O port", 31: "RDMSR",
           32: "WRMSR", 36: "MWAIT", 39: "MONITOR", 40: "PAUSE", 48: "EPT violation", 49: "EPT misconfig",
           52: "preemption timer", 54: "WBINVD", 55: "XSETBV"}
PORTS = {0x20: "PIC", 0x21: "PIC", 0xa0: "PIC", 0xa1: "PIC", 0x40: "PIT", 0x41: "PIT", 0x42: "PIT", 0x43: "PIT",
         0x60: "keyboard", 0x64: "keyboard", 0x70: "RTC", 0x71: "RTC", 0x300: "SMC", 0x304: "SMC", 0x31e: "SMC",
         0x404: "PM1 control", 0x408: "PM timer", 0xcf8: "PCI config", 0xcf9: "reset"}
LAPIC = {0x20: "ID", 0x30: "version", 0x80: "TPR", 0xb0: "EOI", 0xd0: "LDR", 0xe0: "DFR", 0xf0: "SVR", 0x280: "ESR",
         0x300: "ICR low", 0x310: "ICR high", 0x320: "LVT timer", 0x380: "timer count", 0x390: "timer now",
         0x3e0: "timer divide"}
MSRS = {0x10: "TSC", 0x1b: "APIC base", 0x3b: "TSC adjust", 0x1a0: "MISC_ENABLE", 0x6e0: "TSC deadline",
        0x80b: "x2APIC EOI", 0x830: "x2APIC ICR", 0x8b: "microcode", 0xc0000080: "EFER"}
FRAMELESS = re.compile(r"_?(bcopy|bzero|memcpy|memmove|memset|bcopy_\w+|bzero_\w+|secure_memset|__bzero)$")


class Macho:
    def __init__(self, data):
        self.data = data
        if data[:4] in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"):
            wide = data[3] == 0xbf
            n, = struct.unpack_from(">I", data, 4)
            for i in range(n):
                f = struct.unpack_from(">iiQQII" if wide else ">iiIII", data, 8 + i * (32 if wide else 20))
                if f[0] == 0x01000007:
                    self.data = data = data[f[2]:f[2] + f[3]]
                    break
        if data[:8] != b"\xcf\xfa\xed\xfe\x07\0\0\1":
            raise ValueError("no x86_64 Mach-O")
        self.filetype, ncmds, size = struct.unpack_from("<III", data, 12)
        self.segments, self.sections, self.uuid, self.symtab = [], {}, None, None
        o, end = 32, min(32 + size, len(data))
        for _ in range(ncmds):
            if o + 8 > end:
                break
            cmd, csize = struct.unpack_from("<II", data, o)
            if csize < 8 or o + csize > end:
                break
            if cmd == 0x19:
                name, addr, vsize, off, fsize, maxp, initp, nsect, _ = struct.unpack_from("<16sQQQQiiII", data, o + 8)
                name = name.rstrip(b"\0").decode(errors="replace")
                self.segments.append((name, addr, vsize, off, fsize, initp))
                for i in range(min(nsect, (csize - 72) // 80)):
                    sect, seg, a, s = struct.unpack_from("<16s16sQQ", data, o + 72 + 80 * i)
                    self.sections[name, sect.rstrip(b"\0").decode(errors="replace")] = (a, s)
            elif cmd == 0x1b:
                self.uuid = data[o + 8:o + 24]
            elif cmd == 2:
                self.symtab = struct.unpack_from("<4I", data, o + 8)
            o += csize

    def symbols(self):
        if not self.symtab:
            return
        symoff, nsyms, stroff, strsize = self.symtab
        strs = self.data[stroff:stroff + strsize]
        for i in range(nsyms):
            if symoff + 16 * (i + 1) > len(self.data):
                return
            strx, typ, sect, desc, value = struct.unpack_from("<IBBHQ", self.data, symoff + 16 * i)
            if typ & 0xe0 or typ & 0x0e != 0x0e or not strx:
                continue
            yield value, strs[strx:strs.find(b"\0", strx)].decode(errors="replace")

    def read(self, addr, n):
        for name, va, vsize, off, fsize, _ in self.segments:
            if va <= addr and addr + n <= va + fsize:
                return self.data[off + addr - va:off + addr - va + n]
        return b""


class Image:
    """A kernel or kext at its place in the guest."""

    def __init__(self, name, addr, header):
        self.name, self.addr = name, addr
        self.short = "kernel" if name in ("", "com.apple.kernel") else name.split(".")[-1]
        self.macho = Macho(header) if header else None
        self.shift = 0
        if self.macho and self.macho.segments:
            text = [s[1] for s in self.macho.segments if s[0] == "__TEXT"] or [addr]
            self.shift = addr - text[0]
        self.disk, self.starts, self.names, self.maps = None, [], [], []

    def ranges(self):
        for name, va, vsize, _, _, _ in self.macho.segments if self.macho else []:
            if vsize and name != "__LINKEDIT":
                yield va + self.shift, va + self.shift + vsize

    def map_from(self, disk, slide=None):
        """Pieces (link address, size, guest address) of an on-disk Mach-O."""
        self.disk = disk
        if slide is not None or not self.macho:
            return [(s[1], s[2], s[1] + (slide or 0)) for s in disk.segments if s[0] != "__LINKEDIT"]
        out = [(a, s, self.macho.sections[k][0] + self.shift) for k, (a, s) in disk.sections.items()
               if k in self.macho.sections]
        mine = {s[0]: s[1] + self.shift for s in self.macho.segments}
        out += [(s[1], s[2], mine[s[0]]) for s in disk.segments if s[0] in mine and s[0] != "__LINKEDIT"]
        return out

    def set_symbols(self, syms, maps):
        self.maps = maps
        found = {}
        for addr, name in syms:
            for lo, size, to in maps:
                if lo <= addr < lo + size:
                    a = addr - lo + to
                    if a not in found or found[a].startswith("L") or name.startswith("__Z"):
                        found[a] = name
                    break
        self.starts = sorted(found)
        self.names = [found[a] for a in self.starts]

    def function(self, addr):
        i = bisect.bisect_right(self.starts, addr) - 1
        return (self.starts[i], self.names[i]) if i >= 0 else (None, None)

    def code(self, addr, n):
        if self.disk:
            for lo, size, to in self.maps:
                if to <= addr and addr + n <= to + size:
                    return self.disk.read(addr - to + lo, n)
        return b""


class Profile:
    def __init__(self, path):
        data = open(path, "rb").read()
        if data[:8] != b"UVMPROF1":
            sys.exit("%s: not a uvm-vmm profile" % path)
        size, self.version, us, self.slice_ms, self.epoch, self.tsc0, self.tsc_hz = struct.unpack_from("<IIIIQQQ", data, 8)
        self.interval = us * 1000
        self.samples, self.slices, self.images, self.end = [], [], {}, None
        self.collections = []
        o = size
        while o + 8 <= len(data):
            typ, ln = struct.unpack_from("<II", data, o)
            o += 8
            if o + ln > len(data):
                break
            if typ == 1:
                f = struct.unpack_from("<6QIH5B", data, o)
                self.samples.append(f + (struct.unpack_from("<%dQ" % (f[11] + f[12]), data, o + 64),))
            elif typ == 2:
                t0, t1, vcpu, n = struct.unpack_from("<QQII", data, o)
                self.slices.append((t0, t1, vcpu, list(struct.iter_unpack("<IIQQQ", data[o + 24:o + 24 + 32 * n]))))
            elif typ == 3:
                t, addr, ftype, nlen, hlen, _ = struct.unpack_from("<QQIIII", data, o)
                name = data[o + 32:o + 32 + nlen].decode(errors="replace")
                header = data[o + 32 + nlen:o + 32 + nlen + hlen]
                if header or addr not in self.images:
                    self.images[addr] = (name, ftype, header)
            elif typ == 4:
                self.end = struct.unpack_from("<4Q", data, o)
            o += ln


class Symbolizer:
    def __init__(self, prof, args):
        self.images, self.whole = [], []
        for addr, (name, ftype, header) in sorted(prof.images.items()):
            im = Image(name, addr, header)
            if ftype == 12:
                self.whole.append((min(r[0] for r in im.ranges()), max(r[1] for r in im.ranges()), im))
            else:
                self.images.append(im)
        self.args = args
        self.kdk = self.index_kdk(args.kdk) if args.kdk else {}
        self.given = {}
        for spec in args.sym:
            name, files = spec.split("=", 1)
            self.given[name] = files.split(",")
        if not self.images and args.slide is not None:
            im = Image("com.apple.kernel", KERNEL_LO, None)
            self.images.append(im)
        self.ranges = sorted((lo, hi, i) for i, im in enumerate(self.images) for lo, hi in im.ranges())
        if not self.ranges and self.images:
            self.ranges = [(KERNEL_LO, KERNEL_HI, 0)]
        self.los = [r[0] for r in self.ranges]
        self.addrs = [im.addr for im in self.images]
        self.loaded, self.cache, self.stacks = set(), {}, {}

    @staticmethod
    def index_kdk(root):
        out = collections.defaultdict(list)
        for d, dirs, files in os.walk(root):
            dirs[:] = [x for x in dirs if not x.endswith(".dSYM")]
            if os.path.basename(d) == "Kernels":
                out["com.apple.kernel"] += [os.path.join(d, f) for f in sorted(files) if f.startswith("kernel")]
            if "Info.plist" in files:
                try:
                    with open(os.path.join(d, "Info.plist"), "rb") as f:
                        info = plistlib.load(f)
                    exe = info.get("CFBundleExecutable")
                    paths = [os.path.join(d, "MacOS", exe), os.path.join(d, exe)] if exe else []
                    out[info.get("CFBundleIdentifier")] += [p for p in paths if os.path.isfile(p)]
                except Exception as e:
                    print("kprof: %s: %s" % (d, e), file=sys.stderr)
        return out

    def load(self, im):
        """Symbols are read only for images that have samples."""
        self.loaded.add(im)
        given = self.given.get(im.name) or self.given.get(im.short)
        slide = self.args.slide if not im.macho else None
        if given:
            with open(given[0], errors="replace") as f:
                syms = [(int(p[0], 16), p[2]) for p in (line.split(None, 2) for line in f)
                        if len(p) == 3 and p[1] in "tTsS" and re.fullmatch("[0-9a-fA-F]+", p[0])]
            syms = [(a, n.rstrip("\n")) for a, n in syms]
            if len(given) > 1:
                with open(given[1], "rb") as f:
                    maps = im.map_from(Macho(f.read()), slide)
            else:
                base = dict((n, a) for a, n in syms).get("__mh_execute_header", 0)
                maps = [(base, 1 << 40, base + slide if slide is not None else im.addr)]
            im.set_symbols(self.demangle(syms), maps)
            return
        want = im.macho.uuid if im.macho else None
        wrong = None
        paths = self.kdk.get(im.name or "com.apple.kernel", [])
        for path in sorted(paths, key=lambda p: os.path.basename(p) != "kernel"):
            try:
                with open(path, "rb") as f:
                    disk = Macho(f.read())
            except (OSError, ValueError, struct.error):
                continue
            if want and disk.uuid != want and not self.args.any_uuid:
                wrong = path
                continue
            syms = list(disk.symbols())
            bundle = path[:path.rfind("/Contents/")] if "/Contents/" in path else path
            dsym = os.path.join(bundle + ".dSYM/Contents/Resources/DWARF", os.path.basename(path))
            if os.path.isfile(dsym):
                try:
                    with open(dsym, "rb") as f:
                        syms += Macho(f.read()).symbols()
                except (ValueError, struct.error):
                    pass
            im.set_symbols(self.demangle(syms), im.map_from(disk, slide))
            return
        if wrong:
            print("kprof: %s: not the guest's build (UUID differs), no symbols from it" % wrong, file=sys.stderr)

    @staticmethod
    def demangle(syms):
        names = [n[1:] if n.startswith("_") else n for _, n in syms]
        tool = shutil.which("c++filt")
        if tool and any(n.startswith("_Z") for n in names):
            r = subprocess.run([tool, "-n"], input="\n".join(names), capture_output=True, text=True)
            out = r.stdout.split("\n")
            if r.returncode == 0 and len(out) >= len(names):
                names = [short_cxx(o) if n.startswith("_Z") else n for n, o in zip(names, out)]
        return [(a, n) for (a, _), n in zip(syms, names)]

    def image_at(self, addr):
        i = bisect.bisect_right(self.los, addr) - 1
        while i >= 0 and i >= bisect.bisect_right(self.los, addr) - 3:
            if addr < self.ranges[i][1]:
                return self.images[self.ranges[i][2]]
            i -= 1
        return None

    def resolve(self, addr):
        """(label, image name, image, function start)"""
        if addr in self.cache:
            return self.cache[addr]
        im = self.image_at(addr) if addr >= KERNEL_LO else None
        if im:
            if im not in self.loaded:
                self.load(im)
            start, name = im.function(addr)
            pre = "" if im.short == "kernel" else im.short + "`"
            if name:
                r = (pre + name, im.short, im, start)
            else:
                r = ("%s+%#x.." % (im.short, addr - im.addr & ~0xfff), im.short, im, None)
        elif 0 <= addr < 1 << 47:
            r = ("[low address]", "[low address]", None, None)
        else:
            r = ("[%#x..]" % (addr & ~0xfff), "[unknown]", None, None)
            for lo, hi, whole in self.whole:
                if lo <= addr < hi:
                    i = bisect.bisect_right(self.addrs, addr) - 1
                    near = self.images[i].short + "?" if i >= 0 and self.addrs[i] >= lo else "[collection]"
                    r = ("%s+%#x.." % (near, addr & ~0xfff), near, None, None)
        self.cache[addr] = r
        return r

    def caller_of_leaf(self, rip, stack):
        """The return address the frame pointer chain misses, or None."""
        label, _, im, start = self.resolve(rip)
        if not im or start is None or not stack:
            return None
        off = rip - start
        if off == 0:
            return stack[0]
        code = im.code(start, 12)
        if not code:
            return stack[0] if FRAMELESS.match(label) and self.resolve(stack[0])[2] else None
        if code[:4] == b"\xf3\x0f\x1e\xfa":
            code, off = code[4:], off - 4
        if code[:4] == b"\x55\x48\x89\xe5":
            if off <= 0 or im.code(rip, 1) == b"\xc3":
                return stack[0]
            return stack[1] if off == 1 and len(stack) > 1 else None
        likely = None
        for w in stack:
            to = self.resolve(w)[2] if w >= KERNEL_LO else None
            if not to:
                continue
            before = to.code(w - 7, 7)
            if len(before) < 7:
                continue
            if before[2] == 0xe8:
                if w + struct.unpack("<i", before[3:])[0] == start:
                    return w
                likely = likely or w
            elif any(before[7 - n] == 0xff and before[8 - n] >> 3 & 7 == 2 for n in (2, 3, 6, 7)):
                likely = likely or w
        return likely

    def stack(self, s):
        """Labels from the sampled function outwards."""
        rip, flags, nframes, words = s[3], s[10], s[11], s[13]
        if flags & 2:
            return ("[user]",)
        if rip < KERNEL_LO:
            return ("[firmware]",)
        key = (rip, words)
        if key in self.stacks:
            return self.stacks[key]
        frames = words[:nframes]
        out = [self.resolve(rip)[0]]
        extra = self.caller_of_leaf(rip, words[nframes:])
        if extra and extra >= KERNEL_LO and extra not in frames[:1]:
            out.append(self.resolve(extra - 1)[0])
        for a in frames:
            if a < KERNEL_LO:
                out.append("[user]")
                break
            out.append(self.resolve(a - 1)[0])
        out = tuple(out)
        self.stacks[key] = out
        return out


def short_cxx(name):
    """Without the parameters: "IOService::start(IOService*)"."""
    depth = 0
    for i, c in enumerate(name):
        if c == "(" and depth == 0 and not name.startswith("(anonymous", i) and not name.endswith("operator", 0, i):
            return name[:i]
        depth += c == "<"
        depth -= c == ">" and depth > 0
    return name


def exit_name(kind, write, key):
    rw = "write" if write else "read"
    if kind == 1:
        return REASONS.get(key, "reason %d" % key)
    if kind == 2:
        n = PORTS.get(key) or ("COM1" if 0x3f8 <= key < 0x400 else "PCI config" if 0xcfc <= key < 0xd00 else "")
        return ("port %#x %s %s" % (key, "out" if write else "in", n)).rstrip()
    if kind in (3, 10):
        n = ""
        if key >> 12 == 0xfee00:
            n = "LAPIC " + LAPIC.get(key & 0xfff, "")
        elif key >> 12 == 0xfec00:
            n = "IOAPIC"
        elif key >> 12 == 0xfed00:
            n = "HPET"
        return ("MMIO %#x%s %s %s" % (key, ".." if kind == 10 else "", rw, n)).rstrip()
    if kind in (4, 5):
        return ("%s %#x %s" % ("RDMSR" if kind == 4 else "WRMSR", key, MSRS.get(key, ""))).rstrip()
    if kind == 6:
        return "CPUID %#x" % key
    if kind == 7:
        return "RAM first touch, %s" % rw
    return "other"


def overlap(t0, t1, width, first, last):
    """(slice index, share) for each slice that t0..t1 touches."""
    a, b = int(t0 // width), int(t1 // width)
    if a == b or t1 <= t0:
        return [(a, 1.0)] if first <= a <= last else []
    return [(i, (min(t1, (i + 1) * width) - max(t0, i * width)) / (t1 - t0))
            for i in range(max(a, first), min(b, last) + 1)]


def top(counter, n, whole, hide=None):
    out = []
    for name, v in counter.most_common():
        if hide and hide.search(name):
            continue
        if len(out) == n or v * 200 < whole:
            break
        out.append("%s %.0f%%" % (name, 100 * v / whole))
    return ", ".join(out) or "-"


def dump(p, sym, args, shift):
    """Times in ns since the VMM's start. A sample: taken at, from, to, guest TSC, vCPU, kind, exit reason, number of its stack in "stacks"."""
    stacks, samples = {}, []
    for s in p.samples:
        at = stacks.setdefault(sym.stack(s), len(stacks))
        samples.append((s[0], s[1], s[1] + s[6] * p.interval, s[2], s[8], s[9], s[7], at))
    slices = [(t0, t1, vcpu, [(exit_name(k, w, key) if k not in (0, 9) else ("guest", "profiler")[k == 9], k, n, ns)
                              for k, w, key, n, ns in entries if n or ns]) for t0, t1, vcpu, entries in p.slices]
    names = {}
    if args.ktrace:
        with open(args.ktrace, "rb") as f:
            data = f.read()
        n_names, n_events = struct.unpack_from("<QQ", data, 32)
        for event in struct.iter_unpack("<6QIIQ", data[48 + n_names * 32:48 + n_names * 32 + n_events * 64]):
            for word in event[1:5]:
                if KERNEL_LO <= word < KERNEL_HI and word not in names and sym.image_at(word):
                    label, _, im, start = sym.resolve(word)
                    names[word] = label if start is None or word == start else "%s+%d" % (label, word - start)
    out = {"epoch": p.epoch, "t0": p.epoch - shift, "tsc_hz": p.tsc_hz, "interval": p.interval, "stacks": list(stacks), "samples": samples,
           "slices": slices, "names": {"%x" % a: n for a, n in names.items()}}
    with gzip.open(args.dump, "wt") as f:
        json.dump(out, f, separators=(",", ":"))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("file")
    ap.add_argument("--kdk", metavar="DIR")
    ap.add_argument("--sym", action="append", default=[], metavar="NAME=NMLIST[,MACHO]")
    ap.add_argument("--any-uuid", action="store_true")
    ap.add_argument("--slide", type=lambda v: int(v, 16), metavar="HEX")
    ap.add_argument("--t0", metavar="EPOCH|@FILE")
    ap.add_argument("--slice", type=float, default=0.25, metavar="S")
    ap.add_argument("--from", dest="start", type=float, metavar="S")
    ap.add_argument("--to", dest="stop", type=float, metavar="S")
    ap.add_argument("--vcpu", type=int, help="only this vCPU in the tables and folded stacks")
    ap.add_argument("--top", type=int, default=30, metavar="N", help="rows in the tables")
    ap.add_argument("--line-top", type=int, default=4, metavar="N", help="functions per timeline line")
    ap.add_argument("--hide", type=re.compile, metavar="REGEX", help="functions to leave out of the inclusive lists")
    ap.add_argument("--folded", metavar="OUT")
    ap.add_argument("--no-timeline", action="store_true")
    ap.add_argument("--spans", type=float, metavar="MS")
    ap.add_argument("--dump", metavar="OUT", help="samples with function names and slices as gzipped JSON, for budget.py, and nothing else")
    ap.add_argument("--ktrace", metavar="FILE", help="with --dump: name the kernel addresses in this output of ktrace -b too")
    ap.add_argument("--images", action="store_true", help="list the images found in the guest and exit")
    args = ap.parse_args()

    p = Profile(args.file)
    sym = Symbolizer(p, args)
    shift = 0
    if args.t0:
        t0 = open(args.t0[1:]).read() if args.t0.startswith("@") else args.t0
        shift = p.epoch - int(float(t0) * 1e9)
    if args.images:
        for lo, hi, im in sym.whole:
            print("%#x..%#x collection at %#x" % (lo, hi, im.addr))
        for im in sym.images:
            size = sum(hi - lo for lo, hi in im.ranges())
            uuid = im.macho.uuid.hex().upper() if im.macho and im.macho.uuid else "-"
            print("%#x %8d KB %s %s" % (im.addr, size // 1024, uuid, im.name or "(kernel)"))
        return

    if args.dump:
        dump(p, sym, args, shift)
        return

    last = max([s[1] for s in p.slices] + [s[0] for s in p.samples] + [0])
    lo = args.start * 1e9 - shift if args.start is not None else 0
    hi = args.stop * 1e9 - shift if args.stop is not None else last
    nvcpu = len({s[2] for s in p.slices} | {s[8] for s in p.samples})
    print("%s: %.1f s, %d vCPUs, %d samples every %d us, %d kernel images%s" % (
        args.file, last / 1e9, nvcpu, len(p.samples), p.interval // 1000, len(sym.images),
        "; %d interrupts sent, %d ticks lost" % (p.end[2], p.end[3]) if p.end else "; no end record: the VMM was killed"))
    print("time 0 is epoch %.3f%s" % ((p.epoch - shift) / 1e9, "" if args.t0 else " (VMM start)"))

    width = args.slice * 1e9
    first, final = int((lo + shift) // width), int((hi + shift - 1) // width)
    state = collections.defaultdict(lambda: [0.0, 0.0, 0.0, 0.0])
    count = collections.Counter()
    cause = collections.defaultdict(collections.Counter)
    exits = collections.defaultdict(lambda: [0.0, 0.0])
    for t0, t1, vcpu, entries in p.slices:
        inside = max(0, min(t1, hi) - max(t0, lo)) / (t1 - t0) if t1 > t0 else 0
        parts = overlap(t0 + shift, t1 + shift, width, first, final)
        for kind, write, key, n, ns in entries:
            if inside and args.vcpu in (None, vcpu):
                e = exits[kind, write, key]
                e[0] += n * inside
                e[1] += ns * inside
            for i, share in parts:
                for who in (vcpu, "all"):
                    if kind in (0, 1, 9):
                        what = 1 if kind == 0 else 3 if kind == 9 else 0 if key == HLT else 2
                        state[i, who][what] += ns * share
                    if kind == 1:
                        count[i, who] += n * share
                    if kind >= 2 and kind != 9 or kind == 1 and key not in (HLT, 10, 30, 31, 32, 48):
                        cause[i, who][exit_name(kind, write, key)] += ns * share

    self_by = collections.defaultdict(collections.Counter)
    incl_by = collections.defaultdict(collections.Counter)
    self_t, self_vmm, incl_t, image_t = (collections.Counter() for _ in range(4))
    folded = collections.Counter()
    seen = {}
    total = 0.0
    for s in p.samples:
        t, tick, rip, weight, reason, vcpu, kind = s[0], s[1], s[3], s[6], s[7], s[8], s[9]
        if kind == IDLE:
            continue
        end = tick + weight * p.interval
        ns = weight * p.interval
        stack = sym.stack(s)
        names = set(stack)
        for i, share in overlap(tick + shift, end + shift if weight > 1 else tick + shift, width, first, final):
            for who in (vcpu, "all") if vcpu == 0 else ("all",):
                self_by[i, who][stack[0]] += ns * share
                for n in names:
                    incl_by[i, who][n] += ns * share
        if args.vcpu not in (None, vcpu) or end <= lo or tick >= hi:
            continue
        ns *= (min(end, hi) - max(tick, lo)) / (end - tick)
        total += ns
        self_t[stack[0]] += ns
        if kind == VMM:
            self_vmm[stack[0]] += ns
        image_t[stack[0] if stack[0][0] == "[" else sym.resolve(rip)[1]] += ns
        for n in names:
            incl_t[n] += ns
            a, b = seen.get(n, (tick, end))
            seen[n] = (min(a, tick), max(b, end))
        if args.folded:
            leaf = ("[VMM: %s]" % REASONS.get(reason, reason),) if kind == VMM else ()
            folded[";".join(x.replace(";", ":") for x in tuple(reversed(stack)) + leaf)] += ns

    if not args.no_timeline:
        print("\n== timeline: %g s slices; idle, guest, VMM as %% of one vCPU; VMM time by cause" % args.slice)
        for i in range(first, final + 1):
            for who in (0, "all"):
                idle, guest, vmm, prof = (100 * x / width for x in state[i, who])
                if idle + guest + vmm == 0:
                    continue
                print("%8.2f %-5s idle %3.0f guest %3.0f vmm %3.0f%s exits %6d | self: %s | total: %s | exits: %s" % (
                    i * args.slice, "vcpu0" if who == 0 else "all", idle, guest, vmm,
                    " prof %.0f" % prof if prof >= 1 else "", count[i, who],
                    top(self_by[i, who], args.line_top, width), top(incl_by[i, who], args.line_top, width, args.hide),
                    top(cause[i, who], 3, width)))

    if args.spans is not None:
        print("\n-- first seen, last seen, seconds between, ms running")
        for name, (a, b) in sorted(seen.items(), key=lambda x: (x[1][0], -x[1][1])):
            if incl_t[name] >= args.spans * 1e6 and name[0] != "[":
                print("%8.3f %8.3f %7.3f %8.1f  %s" % ((a + shift) / 1e9, (b + shift) / 1e9, (b - a) / 1e9, incl_t[name] / 1e6, name))

    who = "vCPU %d" % args.vcpu if args.vcpu is not None else "all vCPUs"
    print("\n== %.2f to %.2f s, %s: %.0f ms not idle" % ((lo + shift) / 1e9, (hi + shift) / 1e9, who, total / 1e6))
    if total:
        print("\n-- self: ms, % of the time not idle, ms of it in the VMM")
        for name, ns in self_t.most_common(args.top):
            print("%9.1f %5.1f%% %8.1f  %s" % (ns / 1e6, 100 * ns / total, self_vmm[name] / 1e6, name))
        print("\n-- total, with callees")
        rows = [(n, v) for n, v in incl_t.most_common() if not (args.hide and args.hide.search(n))]
        for name, ns in rows[:args.top]:
            print("%9.1f %5.1f%%  %s" % (ns / 1e6, 100 * ns / total, name))
        print("\n-- self by image")
        for name, ns in image_t.most_common(args.top):
            print("%9.1f %5.1f%%  %s" % (ns / 1e6, 100 * ns / total, name))
    for title, kinds in (("exits by reason", (1,)), ("exits by port, address, register", (2, 3, 4, 5, 6, 7, 8, 10))):
        rows = sorted(((v[1], v[0], k) for k, v in exits.items() if k[0] in kinds), reverse=True)
        print("\n-- %s: ms in the VMM, count, us each" % title)
        for ns, n, k in rows[:args.top]:
            print("%9.1f %9d %8.1f  %s" % (ns / 1e6, round(n), ns / n / 1e3 if n else 0, exit_name(*k)))
    n, ns = exits[9, 0, 0]
    if n:
        print("\nprofiler: %.1f ms taking %d samples, %.1f us each, not counted above" % (ns / 1e6, n, ns / n / 1e3))
    if args.folded:
        with open(args.folded, "w") as f:
            for stack, ns in sorted(folded.items()):
                f.write("%s %d\n" % (stack, round(ns / 1e3)))


if __name__ == "__main__":
    try:
        main()
    except BrokenPipeError:
        sys.stderr.close()
