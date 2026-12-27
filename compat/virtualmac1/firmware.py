#!/usr/bin/env python3
"""firmware.py BUILD [FILE...]: every PC firmware file on the system disk where a VM could take it from, and what is inside: its volumes, drivers by name, and the words that starting macOS would need. With names of files in Virtualization.framework: what their single parts say."""
import hashlib, lzma, re, struct, sys, uuid
from look import volume

ROOTS = ["/System/Library/Frameworks/Virtualization.framework", "/System/Library/Frameworks/Hypervisor.framework", "/System/Library/Frameworks/ParavirtualizedGraphics.framework", "/usr/standalone", "/usr/share/firmware", "/usr/local", "/usr/libexec/firmwarecheckers", "/System/Library/CoreServices/boot.efi"]
NAMES = re.compile(r"virtual|hyperv|vmm|avp|vzg|firmware|efi|smc|bhyve|seabios|ovmf", re.I)
WORDS = re.compile(r"hfs|apfs|apple|VMM-|SMC|OSK|boot\.efi|bless|Acidanthera|OpenCore|EDK|Mac(?!h)|SecureBoot|OVMF|virtio|SMBIOS|BdsDxe|CoreServices", re.I)
KINDS = {0x4: "PEI core", 0x5: "DXE core", 0x6: "PEIM", 0x7: "driver", 0x9: "application", 0xB: "volume", 0xA: "SMM", 0x2: "freeform", 0x3: "SEC", 0x1: "raw"}


def sections(b, at, end, out, name):
    while at + 4 <= end:
        n = int.from_bytes(b[at:at + 3], "little")
        t, h = b[at + 3], 4
        if n == 0xFFFFFF:
            n, h = struct.unpack_from("<I", b, at + 4)[0], 8
        if n < h or at + n > end:
            return
        body = b[at + h:at + n]
        if t == 0x02:
            g, off, _ = uuid.UUID(bytes_le=body[:16]), *struct.unpack_from("<2H", body, 16)
            data = b[at + off:at + n]
            if str(g) == "ee4e5898-3914-4259-9d6e-dc7bd79403cf":
                data = lzma.decompress(data, lzma.FORMAT_ALONE)
            elif str(g) not in ("fc1bcdb0-7d31-49aa-936a-a4600d9dd083",):
                out["other"].append("packed as " + str(g))
            out["text"].append(data)
            sections(data, 0, len(data), out, name)
        elif t == 0x15:
            name[0] = body.decode("utf-16-le", "replace").rstrip("\0")
        elif t == 0x17:
            volumes(body, out)
        elif t in (0x10, 0x12):
            name[1] += len(body)
            out["code"].append((name, "program", body))
        elif t in (0x18, 0x19):
            out["code"].append((name, "guid " + str(uuid.UUID(bytes_le=body[:16])) if t == 0x18 else "raw", body))
        at += n + 3 & ~3


def volumes(b, out):
    for m in re.finditer(b"_FVH", b):
        at = m.start() - 40
        if at < 0:
            continue
        size, _, _, head, _, ext = struct.unpack_from("<Q4sI3H", b, at + 32)
        g = str(uuid.UUID(bytes_le=b[at + 16:at + 32]))
        if at + size > len(b) or head < 56:
            continue
        out["volumes"].append((hex(at), hex(size), g[:8]))
        if g[:8] not in ("8c8ce578", "5473c07a"):
            continue
        p = at + (ext + struct.unpack_from("<I", b, at + ext + 16)[0] + 7 & ~7 if ext else head)
        while p + 24 <= at + size:
            n, t, a = int.from_bytes(b[p + 20:p + 23], "little"), b[p + 18], b[p + 19]
            h = 32 if a & 1 else 24
            if a & 1:
                n, = struct.unpack_from("<Q", b, p + 24)
            if n < h or n >= 0xFFFFFF and not a & 1 or p + n > at + size:
                break
            name = [str(uuid.UUID(bytes_le=b[p:p + 16])), 0]
            if t == 0x1:
                out["code"].append((name, "raw file", b[p + h:p + n]))
            if t not in (0x1, 0xF0):
                sections(b, p + h, p + n, out, name)
            if t != 0xF0:
                out["files"].append((KINDS.get(t, hex(t)), *name))
            p += n + 7 & ~7


def words(b):
    t = {m.group().decode() for m in re.finditer(rb"[ -~]{4,120}", b)} | {m.group().decode("utf-16-le") for m in re.finditer(rb"(?:[ -~]\0){4,120}", b)}
    return {x for x in t if WORDS.search(x)}


def inside(b):
    """What each part of a firmware says of itself, for those that decide whether macOS starts."""
    out = {"volumes": [], "files": [], "text": [b], "other": [], "code": []}
    volumes(b, out)
    for name, kind, body in out["code"]:
        t = {m.group().decode() for m in re.finditer(rb"[ -~]{5,140}", body)} | {"L" + m.group().decode("utf-16-le") for m in re.finditer(rb"(?:[ -~]\0){4,140}", body)}
        t = sorted(x for x in t if len(re.findall(r"[A-Za-z0-9 _.%/-]", x)) > 0.85 * len(x) and re.search(r"[A-Za-z]{3}|\d{3}", x))
        print("PART", name[0], "|", kind, len(body), body[:4].hex(), "|", t if re.search(r"Apple|Juniper|Smbios|Acpi|Platform|Bds|Security|Fat$|SecMain|-", name[0]) or kind != "program" else len(t))
        for m in re.finditer(rb"DSDT|SSDT|FACP|APIC|HPET|MCFG", body):
            n, = struct.unpack_from("<I", body, m.start() + 4)
            if 36 <= n < 1 << 17 and m.start() + n <= len(body):
                print("  ACPI", m.group().decode(), n, sorted({x.decode() for x in re.findall(rb"[A-Z_]{3}[A-Z0-9_]|[A-Z]{3}\d{4}|[a-z]{4,12}", body[m.start():m.start() + n])})[:200])


def tell(path, b):
    print("FILE", path, len(b), hashlib.sha256(b).hexdigest()[:16])
    out = {"volumes": [], "files": [], "text": [b], "other": [], "code": []}
    volumes(b, out)
    print("  volumes", out["volumes"], *out["other"])
    for kind in sorted({f[0] for f in out["files"]}):
        print("  ", kind, sorted({f[1] for f in out["files"] if f[0] == kind}))
    print("  words", sorted(set().union(*map(words, out["text"])))[:260])


if __name__ == "__main__":
    e, im, v = volume(sys.argv[1])
    print("##", e["version"], e["build"], flush=True)
    if sys.argv[2:]:
        for f in sys.argv[2:]:
            print("=====", f)
            inside(v.open(ROOTS[0] + "/Versions/A/Resources/" + f))
        sys.exit()
    for top in ("/System/Library/PrivateFrameworks", "/System/Library/Frameworks", "/usr/libexec", "/usr/share", "/System/Library/CoreServices", "/usr/standalone"):
        try:
            print(top, sorted(n for n in v.dir(v.find(top)[0]) if NAMES.search(n)))
        except FileNotFoundError:
            print("none", top)
    for root in ROOTS:
        try:
            for p, o, k in v.walk(root):
                if k != 8:
                    continue
                n = v.size(o)
                if not 1024 < n < 64 << 20 or not (re.search(r"\.(fd|bin|rom|efi|img|im4p|scap|fv)$|/Resources/[^/.]+$", p)):
                    continue
                b = v.content(o)
                if b"_FVH" in b:
                    tell(p, b)
                elif not p.startswith("/usr/standalone"):
                    print("other", p, n, b[:8].hex())
        except FileNotFoundError:
            print("none", root)
    print("read", im.read >> 20, "MB")
