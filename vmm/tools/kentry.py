#!/usr/bin/env python3
"""Describe what boot.efi handed the macOS kernel, from a capture written by
uvm-vmm with UVM_VMM_KDUMP: registers, boot_args, the EFI memory map, the
flattened device tree and the kernel collection's place in memory.
Usage: kentry.py DIR"""
import os, struct, sys

d = sys.argv[1]
regs, segs = {}, {}
for line in open(os.path.join(d, "regs")):
    p = line.split()
    if p[0] == "seg":
        segs[p[1]] = [int(x, 16) for x in p[2:]]
    else:
        regs[p[0]] = int(p[1], 16)
mem = open(os.path.join(d, "mem"), "rb")

def rd(addr, n):
    mem.seek(addr)
    b = mem.read(n)
    return b + bytes(n - len(b))

print("== registers")
print(" ".join("%s=%#x" % (k, regs[k]) for k in ("rip", "rax", "rdi", "rsp", "cr0", "cr3", "cr4", "efer", "rflags")))
for k, v in segs.items():
    print("  %-4s sel=%#x base=%#x limit=%#x access=%#x" % (k, *v))

ba = regs["rdi"] & 0xffffffff
b = rd(ba, 4096)
rev, ver, efimode, dbg, flags = struct.unpack_from("<HHBBH", b, 0)
cmd = b[8:8 + 1024].split(b"\0")[0].decode(errors="replace")
o = 8 + 1024
mm, mmsize, mmdesc, mmver = struct.unpack_from("<4I", b, o); o += 16
o += 24  # VideoV1
dtp, dtlen, kaddr, ksize, rtstart, rtcount = struct.unpack_from("<6I", b, o); o += 24
rtvirt, = struct.unpack_from("<Q", b, o); o += 8
systab, kslide, perfs, perfz, kss, ksz = struct.unpack_from("<6I", b, o); o += 24 + 4
bootmem, bootmemsz, physmem, fsb, pcibase = struct.unpack_from("<5Q", b, o); o += 40
pcis, pcie, csr, csrcap, plimit = struct.unpack_from("<5I", b, o); o += 20
pms, pme = struct.unpack_from("<HH", b, o); o += 4
vid = struct.unpack_from("<IIIII28xQ", b, o); o += 56
apfss, apfsz = struct.unpack_from("<II", b, o); o += 8
kchdrs, arvh, arvhs, arvm, arvms, bsh, bshs, bsm, bsms = struct.unpack_from("<9Q", b, o)
print("== boot_args at %#x: revision %d version %d efiMode %d debugMode %#x flags %#x" % (ba, rev, ver, efimode, dbg, flags))
for name, v in [("CommandLine", repr(cmd)), ("MemoryMap", "%#x size %#x desc %d ver %d" % (mm, mmsize, mmdesc, mmver)),
                ("deviceTree", "%#x len %#x" % (dtp, dtlen)), ("kaddr", "%#x ksize %#x" % (kaddr, ksize)),
                ("efiRuntime", "pages %#x count %d virt %#x" % (rtstart, rtcount, rtvirt)), ("efiSystemTable", "%#x" % systab),
                ("kslide", "%#x" % kslide), ("performanceData", "%#x %#x" % (perfs, perfz)), ("keyStore", "%#x %#x" % (kss, ksz)),
                ("bootMem", "%#x %#x" % (bootmem, bootmemsz)), ("PhysicalMemorySize", "%#x" % physmem), ("FSBFrequency", fsb),
                ("pciConfigSpace", "%#x buses %d-%d" % (pcibase, pcis, pcie)), ("csr", "active %#x caps %#x" % (csr, csrcap)),
                ("boot_SMC_plimit", plimit), ("bootProgressMeter", "%d %d" % (pms, pme)),
                ("Video", "base %#x display %d rowbytes %d w %d h %d depth %d" % (vid[5], vid[0], vid[1], vid[2], vid[3], vid[4])),
                ("apfsData", "%#x %#x" % (apfss, apfsz)), ("KC_hdrs_vaddr", "%#x" % kchdrs),
                ("arvRootHash", "%#x %#x" % (arvh, arvhs)), ("arvManifest", "%#x %#x" % (arvm, arvms)),
                ("bsARVRootHash", "%#x %#x" % (bsh, bshs)), ("bsARVManifest", "%#x %#x" % (bsm, bsms))]:
    print("  %-18s %s" % (name, v))

print("== EFI memory map")
types = "Reserved LoaderCode LoaderData BootCode BootData RtCode RtData Conventional Unusable AcpiReclaim AcpiNvs MMIO MMIOPort PalCode Persistent".split()
m = rd(mm, mmsize)
for i in range(0, mmsize, mmdesc or 40):
    t, _, phys, virt, n, attr = struct.unpack_from("<IIQQQQ", m, i)
    print("  %-12s phys %#012x virt %#018x pages %#8x attr %#x" % (types[t] if t < len(types) else t, phys, virt, n, attr))

print("== device tree")
dt = rd(dtp, dtlen)
def node(off, depth):
    nprops, nkids = struct.unpack_from("<II", dt, off); off += 8
    for _ in range(nprops):
        name = dt[off:off + 32].split(b"\0")[0].decode(errors="replace")
        ln, = struct.unpack_from("<I", dt, off + 32)
        ln &= 0x7fffffff
        val = dt[off + 36:off + 36 + ln]
        off += 36 + ((ln + 3) & ~3)
        if name in ("random-seed", "boot-objects-path") or "seed" in name:
            shown = "<%d bytes>" % ln
        elif val and all(32 <= c < 127 for c in val.rstrip(b"\0")) and val.rstrip(b"\0"):
            shown = repr(val.rstrip(b"\0").decode())
        else:
            shown = val[:48].hex() + ("..." if ln > 48 else "") + " (%d)" % ln
        print("  " + "  " * depth + "%s = %s" % (name, shown))
    for _ in range(nkids):
        print("  " + "  " * depth + "{")
        off = node(off, depth + 1)
        print("  " + "  " * depth + "}")
    return off
node(0, 0)

print("== kernel collection")
kc = kchdrs - 0xffffff8000000000 if kchdrs >= 0xffffff8000000000 else kchdrs
for cand in [kaddr, kc]:
    if cand is None:
        continue
    h = rd(cand, 32)
    magic, cpu, sub, ftype, ncmds, sz = struct.unpack_from("<IiiIII", h, 0)
    print("  at %#x: magic %#x filetype %d ncmds %d" % (cand, magic, ftype, ncmds))
