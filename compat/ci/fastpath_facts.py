#!/usr/bin/env python3
"""fastpath_facts.py ROOT WORK: facts about an unpacked macOS recovery system."""
import hashlib, os, plistlib, re, struct, subprocess, sys

root, work = sys.argv[1:]
os.makedirs(work, exist_ok=True)
P = lambda p: os.path.join(root, p)


def say(k, v):
    print("FACT %s: %s" % (k, v))


def lzss(src, size):
    text, r, out, i, flags = bytearray(b" " * 4096), 4096 - 18, bytearray(), 0, 0
    while len(out) < size and i < len(src):
        flags >>= 1
        if not flags & 256:
            flags = src[i] | 0xFF00
            i += 1
        if flags & 1:
            c = src[i]
            i += 1
            out.append(c)
            text[r] = c
            r = (r + 1) & 4095
        else:
            a, b = src[i], src[i + 1]
            i += 2
            a |= (b & 0xF0) << 4
            for k in range((b & 15) + 3):
                c = text[(a + k) & 4095]
                out.append(c)
                text[r] = c
                r = (r + 1) & 4095
    return bytes(out[:size])


def unpack(data):
    """The x86_64 kernel in a kernel file, and how it was stored."""
    how = []
    if data[:4] == b"\xca\xfe\xba\xbe":
        n = struct.unpack(">I", data[4:8])[0]
        arches = [struct.unpack(">5I", data[8 + 20 * k:28 + 20 * k]) for k in range(n)]
        how.append("fat(%s)" % ",".join({7: "i386", 0x01000007: "x86_64"}.get(a[0], hex(a[0])) for a in arches))
        a = next(a for a in arches if a[0] == 0x01000007)
        data = data[a[2]:a[2] + a[3]]
    if data[:4] == b"comp":
        kind = data[4:8].decode()
        adler, size, packed = struct.unpack(">3I", data[8:20])
        how.append("%s %d of %d bytes" % (kind, packed, size))
        body = data[0x180:0x180 + packed]
        if kind == "lzss":
            data = lzss(body, size)
        else:
            p = os.path.join(work, "k")
            open(p, "wb").write(b"bvxn" + struct.pack("<2I", size, len(body)) + body + b"bvx$")
            subprocess.run(["lzfse", "-decode", "-i", p, "-o", p + ".out"], check=True)
            data = open(p + ".out", "rb").read()
        import zlib
        how.append("checksum %s" % ("good" if zlib.adler32(data) == adler else "BAD"))
    return data, how or ["plain"]


def commands(m, h=0):
    n, at = struct.unpack_from("<I", m, h + 16)[0], h + 32
    for _ in range(n):
        cmd, size = struct.unpack_from("<2I", m, at)
        yield cmd, at
        at += size


def name(b):
    return b.split(b"\0")[0].decode("latin1")


def kernel(m):
    ftype = struct.unpack_from("<I", m, 12)[0]
    h, kexts = 0, []
    if ftype == 12:
        for c, at in commands(m):
            if c == 0x80000035:
                off, n = struct.unpack_from("<QI", m, at + 16)
                kexts.append(name(m[at + n:at + n + 128]))
                if kexts[-1] == "com.apple.kernel":
                    h = off
    segs = {name(m[at + 8:at + 24]): struct.unpack_from("<4Q", m, at + 24) for c, at in commands(m, h) if c == 0x19}
    outer = {name(m[at + 8:at + 24]): struct.unpack_from("<4Q", m, at + 24) for c, at in commands(m) if c == 0x19}
    syms = {}
    for c, at in commands(m, h):
        if c == 2:
            so, n, sto, sts = struct.unpack_from("<4I", m, at + 8)
            if so + 16 * n <= len(m):
                for k in range(n):
                    x, t, _, _, val = struct.unpack_from("<IBBHQ", m, so + 16 * k)
                    if t & 0xEE == 0xE and x < sts:
                        syms[name(m[sto + x:sto + x + 200])] = val
    return ftype, h, segs, outer, syms, kexts


def code(m, segs, syms, fn, limit=0x4000):
    if fn not in syms:
        return None
    a = syms[fn]
    end = min([v for v in syms.values() if v > a] + [a + limit])
    for va, vs, fo, fs in segs.values():
        if va <= a < va + vs:
            return m[fo + a - va:fo + min(end, va + fs) - va]


sv = P("System/Library/CoreServices/SystemVersion.plist")
for l in ("ProductVersion", "ProductBuildVersion"):
    say(l, plistlib.load(open(sv, "rb")).get(l) if os.path.isfile(sv) and os.path.getsize(sv) else "?")
found = []
for dirpath, _, files in os.walk(root):
    for f in files:
        if f in ("kernelcache", "prelinkedkernel", "immutablekernel", "mach_kernel", "BootKernelExtensions.kc", "SystemKernelExtensions.kc") or (f == "kernel" and dirpath.endswith("Kernels")):
            p = os.path.join(dirpath, f)
            found.append((os.path.relpath(p, root), os.path.getsize(p)))
say("kernel files", "; ".join("%s (%d)" % x for x in found))
order = ["BootKernelExtensions.kc", "prelinkedkernel", "immutablekernel", "kernelcache"]
pick = [f for o in order for f in found if os.path.basename(f[0]) == o and f[1]]
if not pick:  # hard links: 7z has the contents under the volume's private folder
    for dirpath, _, files in os.walk(root):
        for f in files if "HFS+ Private Data" in dirpath else ():
            p = os.path.join(dirpath, f)
            if os.path.getsize(p) > 5 << 20:
                with open(p, "rb") as fh:
                    b = fh.read(16)
                if b[:4] == b"comp" or (b[:4] == b"\xcf\xfa\xed\xfe" and b[12] in (2, 12)):
                    pick.append((os.path.relpath(p, root), os.path.getsize(p)))
info = None
if pick:
    m, how = unpack(open(P(pick[0][0]), "rb").read())
    say("used", pick[0][0]); say("stored", ", ".join(how))
    say("sha256 of the kernel", hashlib.sha256(m).hexdigest()[:16])
    ftype, h, segs, outer, syms, kexts = kernel(m)
    say("form", {12: "collection (MH_FILESET)", 2: "single file with drivers (MH_EXECUTE)"}.get(ftype, ftype))
    say("version", (re.search(rb"Darwin Kernel Version [^\0\n]{5,120}", m) or [b"?"])[0].decode())
    say("symbols", len(syms))
    say("lowest and highest segment", "%#x %#x" % (min(s[0] for s in outer.values() if s[1]), max(s[0] + s[1] for s in outer.values() if s[1])))
    say("segments", " ".join("%s@%x+%x" % (k, s[0], s[1]) for k, s in outer.items()))
    for fn in ("_pmap_init", "_vm_page_init_local_q", "_start", "__start", "_pstart", "_prelink_info"):
        say("symbol " + fn, hex(syms[fn]) if fn in syms else "none")
    c = code(m, segs, syms, "_pmap_init")
    if c:
        for label, pat in (("15.4+", "b981012000"), ("13.x to 15.3", "b941011000"), ("12.x to 13.0", "b941010100")):
            say("pmap_init constant " + label, c.count(bytes.fromhex(pat)))
        targets = [v for k, v in syms.items() if k in ("_memset", "_bzero", "___bzero", "_blkclr", "_bzero_phys")]
        n = sum(1 for i in range(len(c) - 5) if c[i] == 0xE8 and (syms["_pmap_init"] + i + 5 + struct.unpack_from("<i", c, i + 1)[0]) % 2**64 in targets)
        say("pmap_init calls to clear memory", n)
    for s in ("delay_above_gb", "max_valid_dma_addr", "keepsyms", "-x\0", "root-matching", "boot-uuid", "vsock", "Unsupported CPU", "ionetworkstack.user-client", "HVTSC", "hfs_mountroot", "no random seed"):
        say("text %r" % s.strip("\0"), m.count(s.encode()))
    at = outer.get("__PRELINK_INFO")
    if at and at[3]:
        x = m[at[2]:at[2] + at[3]].rstrip(b"\0")
        open(os.path.join(work, "prelink.xml"), "wb").write(x)
        ids = re.findall(rb"<key>CFBundleIdentifier</key>\s*<string(?: ID=\"\d+\")?>([^<]+)<", x)
        info = sorted({i.decode() for i in ids})
        say("drivers in it", len(info))
        for part in re.split(rb"(?=<key>_PrelinkBundlePath</key>)|(?=<key>CFBundleDevelopmentRegion</key>)", x):
            if b"IOVirtIO" in part or b"AppleVirtIO" in part:
                for cls, match in re.findall(rb"<key>IOClass</key>\s*<string[^>]*>([^<]*)</string>(?:(?!<key>IOClass).)*?<key>IO(?:VirtIO|PCI)PrimaryMatch</key>\s*<string[^>]*>([^<]*)<", part, re.S):
                    say("virtio in the kernel file", "%s %s" % (cls.decode(), match.decode()))
    say("virtio names", " ".join(sorted({x.decode() for x in re.findall(rb"\0(AppleVirtIO[A-Za-z0-9]{0,30})\0", m)})))
    if kexts:
        info = sorted(set(kexts) | set(info or []))
    say("drivers we use", " ".join(i for i in info or [] if re.search(r"virtio|ahci|8254|82574|vmxnet|hfs|apfs|IONetworkingFamily|BSDKernel|ACPIPlatform|AppleSMC|SkywalkFamily|vsock", i, re.I)))
ext = P("System/Library/Extensions")
for dirpath, dirs, files in os.walk(ext):
    if "Info.plist" in files and re.search(r"VirtIO|AppleAHCIPort|8254X|82574L|vmxnet3", dirpath, re.I):
        try:
            pl = plistlib.load(open(os.path.join(dirpath, "Info.plist"), "rb"))
        except Exception as e:
            continue
        ps = pl.get("IOKitPersonalities", {})
        say("driver " + pl.get("CFBundleIdentifier", "?") + " " + str(pl.get("CFBundleVersion")), "; ".join("%s: %s" % (k, {q: w for q, w in v.items() if re.search("Match|ProviderClass|IOClass", q)}) for k, v in ps.items())[:900])
caches = []
for base in ("private/var/db/dyld", "System/Library/dyld", "System/Cryptexes/OS/System/Library/dyld"):
    if os.path.isdir(P(base)):
        for f in sorted(os.listdir(P(base))):
            p = os.path.join(P(base), f)
            if not os.path.isfile(p):
                continue
            line = "%s/%s %d" % (base, f, os.path.getsize(p))
            with open(p, "rb") as fh:
                hd = fh.read(0x400)
                if hd[:7] == b"dyld_v1":
                    cs, cl = struct.unpack_from("<2Q", hd, 0x28)
                    if cs and cl:
                        fh.seek(cs)
                        b = fh.read(min(cl, 4096))
                        cd = b.find(b"\xfa\xde\x0c\x02")
                        if cd >= 0:
                            line += " signature %d bytes, hash size %d type %d page 2^%d" % (cl, b[cd + 36], b[cd + 37], b[cd + 39])
                    else:
                        line += " no signature"
            caches.append(line)
for c in caches or ["none"]:
    say("library cache", c)
for f in ("private/etc/rc.cdrom", "private/etc/rc.install", "private/etc/rc.cdrom.sh", "sbin/launchd", "bin/launchctl", "sbin/mount_tmpfs", "sbin/mount_apfs", "sbin/mount_hfs", "usr/lib/dyld", "usr/lib/libSystem.B.dylib", "usr/lib/system/libsystem_kernel.dylib",
          "usr/libexec/configd", "usr/sbin/mDNSResponder", "usr/libexec/opendirectoryd", "usr/bin/curl", "usr/bin/nslookup", "usr/bin/dig", "bin/bash", "bin/zsh", "sbin/shutdown", "sbin/reboot", "usr/bin/perl", "usr/bin/python", "System/Library/xpc/launchd.plist",
          "System/Library/Templates/Data", "System/Volumes/Data", "System/Library/Frameworks/IOKit.framework/Versions/A/IOKit"):
    p = P(f)
    say("file /" + f, ("folder" if os.path.isdir(p) else os.path.getsize(p)) if os.path.exists(p) else "link" if os.path.islink(p) else "no")
kernlib = P("usr/lib/system/libsystem_kernel.dylib")
blob = open(kernlib, "rb").read() if os.path.isfile(kernlib) else b"".join(open(P(c.split(" ")[0]), "rb").read() for c in caches if os.path.basename(c.split(" ")[0]) in ("dyld_shared_cache_x86_64", "dyld_shared_cache_x86_64.1", "dyld_shared_cache_x86_64.01"))
for s in ("_host_get_io_main", "_host_get_io_master", "_vsock", "mach_msg2_trap"):
    say("libraries name " + s, blob.count(s.encode() + b"\0"))
