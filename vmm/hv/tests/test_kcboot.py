#!/usr/bin/env python3
"""Loads made-up kernels of each form with the VMM's own code, without a VM: test_kcboot.py [CC]

Forms: a collection (macOS 11 on) and one program with its drivers inside (up to 10.15), the latter also packed for
tools/unpack-kernel.py; pmap_init as each macOS has it. kcload_check.py is the judge.
"""
import glob, os, struct, subprocess, sys, tempfile, zlib

here = os.path.dirname(os.path.abspath(__file__))
hv = os.path.dirname(here)
out = tempfile.mkdtemp()
BASE = 0xFFFFFF8000000000
UNPACK = os.path.join(hv, "..", "tools", "unpack-kernel.py")


def segment(name, va, vs, fo, fs):
    return struct.pack("<2I16s4Q4I", 0x19, 72, name.encode(), va, vs, fo, fs, 7, 5, 0, 0)


def thread(rip):
    return struct.pack("<4I21Q", 5, 184, 4, 42, *[rip if i == 16 else 0 for i in range(21)])


def macho(filetype, commands):
    body = b"".join(commands)
    return struct.pack("<8I", 0xFEEDFACF, 0x01000007, 3, filetype, len(commands), len(body), 1, 0) + body


def symbols(table):
    names, entries = b"\0", b""
    for name, value in table.items():
        entries += struct.pack("<IBBHQ", len(names), 0xF, 1, 0, value)
        names += name.encode() + b"\0"
    return entries, names


# cmpl $0, 0x70(%rdi); movl $1, 0x70(%r12), movl $1, 0x74(%rax) and movl $1, 0x70(%rbx).
GETTER = bytes.fromhex("5548 89e5 837f7000 0f95c0 5dc3".replace(" ", ""))
LOOKUP = b"\x90" * 9 + bytes.fromhex("41c744247001000000 c7407401000000 c7437001000000".replace(" ", ""))


def pmap_init(how):
    """PMAP is at BASE + 0x201000, _memset at + 0x202000."""
    if how == "memset":
        return b"\x90" * 9 + b"\xe8" + struct.pack("<i", 0x202000 - 0x201000 - 14) + b"\x90" * 20
    if how == "twice":
        return pmap_init("memset") + b"\xe8" + struct.pack("<i", 0x202000 - 0x201000 - 39) + b"\x90" * 20
    return b"\x90" * 7 + bytes.fromhex(how) + b"\xe8" + b"\x11" * 4 + b"\x90" * 20


def kernel(how, fileset, lookup=None):
    """Segments as Apple lays them out: __HIB below __TEXT, drivers behind the kernel."""
    head = 0x1000
    text = bytearray(b"\x90" * 0x3000)
    text[0x1000:0x1000 + len(pmap_init(how))] = pmap_init(how)
    text[0x1900:0x1900 + len(GETTER)] = GETTER
    text[0x1A00:0x1A00 + len(lookup or LOOKUP)] = lookup or LOOKUP
    text[0x1B00:0x1B02] = b"\x31\xc0"
    driver = struct.pack("<I", 0xFEEDFACF) + os.urandom(0xFFC)
    listing = b"""<dict><key>_PrelinkInfoDictionary</key><array><dict><key>_PrelinkBundlePath</key><string>a</string>
<key>CFBundleIdentifier</key><string>com.apple.test</string><key>_PrelinkExecutableSize</key><integer size="64" ID="1">0x1000</integer>
<key>_PrelinkExecutableSourceAddr</key><integer ID="2" size="64">%#x</integer>
<key>_PrelinkExecutableLoadAddr</key><integer size="64" ID="3">0xffffff7f80800000</integer><key>AppleSecurityExtension</key><true/></dict>
<dict ID="4"><key>AppleSecurityExtension</key><true/><key>IOKitPersonalities</key><dict/><key>OSBundleLibraries</key><dict><key>com.apple.kpi.bsd</key><string>1</string></dict>
<key>CFBundleIdentifier</key><string ID="5">com.apple.wall</string><key>More</key><dict><key>a</key><string>b</string></dict></dict>
<dict><key>CFBundleIdentifier</key><string>com.apple.last</string><key>AppleSecurityExtension</key><true/></dict></array></dict>""" % (BASE + 0x300000)
    info = listing.ljust(0x1000, b"\0")
    hib = b"\xfa\xfc" + bytes(0xFFE)
    table, names = symbols({"_pstart": BASE + 0x100000, "_pmap_init": BASE + 0x201000, "_after": BASE + 0x201800, "_pmap_get_vm_map_cs_enforced": BASE + 0x201900,
                            "_vm_shared_region_lookup": BASE + 0x201A00, "_pmap_set_vm_map_cs_enforced": BASE + 0x201B00, "_end": BASE + 0x201C00, "_memset": BASE + 0x202000, "_last": BASE + 0x202800})
    link = (table + names).ljust(0x1000, b"\0")
    parts, commands, at = [], [], 0x4000 if fileset else 0
    for name, va, data, vs in (("__TEXT", 0x200000, text, 0x3000), ("__DATA", 0x203000, os.urandom(0x1000), 0x5000), ("__HIB", 0x100000, hib, 0x1000),
                               ("__PRELINK_TEXT", 0x300000, driver, 0x1000), ("__PRELINK_INFO", 0x301000, info, 0x1000), ("__CTF", 0x302000, os.urandom(0x1000), 0),
                               ("__LINKEDIT", 0x302000, link, 0x1000)):
        commands.append(segment(name, BASE + va, vs, at, len(data)))
        if name == "__LINKEDIT":
            commands.append(struct.pack("<6I", 2, 24, at, len(table) // 16, at + len(table), len(names)))
        parts.append(bytes(data))
        at += len(data)
    commands.append(thread(BASE + 0x100000))
    if not fileset:
        h = macho(2, commands)
        parts[0] = h + parts[0][len(h):]
        return b"".join(parts)
    entry = b"com.apple.kernel\0".ljust(24, b"\0")
    inner = macho(2, commands)
    parts[0] = inner + parts[0][len(inner):]
    outer = [segment("__TEXT", BASE + 0x400000, 0x4000, 0, 0x4000)] + [c for c in commands if c[:4] == b"\x19\0\0\0" and b"__TEXT\0" not in c]
    outer.insert(1, segment("__TEXT_EXEC", BASE + 0x200000, 0x3000, 0x4000, 0x3000))
    outer += [struct.pack("<2I2Q2I", 0x80000035, 32 + len(entry), BASE + 0x200000, 0x4000, 32, 0) + entry, thread(BASE + 0x100000)]
    return macho(12, outer).ljust(0x4000, b"\0") + b"".join(parts)


def lzss(data):
    """Runs of the last byte only, which is all the reader's window needs to be tried."""
    out, i, items = bytearray(), 0, []
    window, at = bytearray(b" " * 4096), 4078
    while i < len(data):
        n, back = 0, (at - 1) & 4095
        while n < 18 and i + n < len(data) and data[i + n] == window[back]:
            n += 1
        n = n if n >= 3 else 0
        items.append((bytes([back & 255, back >> 4 & 0xF0 | n - 3]), 0) if n else (data[i:i + 1], 1))
        for b in data[i:i + max(n, 1)]:
            window[at] = b
            at = (at + 1) & 4095
        i += max(n, 1)
    for k in range(0, len(items), 8):
        out.append(sum(literal << j for j, (_, literal) in enumerate(items[k:k + 8])))
        out += b"".join(b for b, _ in items[k:k + 8])
    return bytes(out)


def packed(data):
    body = lzss(data)
    one = (b"complzss" + struct.pack(">3I", zlib.adler32(data), len(data), len(body))).ljust(0x180, b"\0") + body
    return struct.pack(">7I", 0xCAFEBABE, 1, 0x01000007, 3, 0x1000, len(one), 12).ljust(0x1000, b"\0") + one


def write(name, data):
    path = os.path.join(out, name)
    with open(path, "wb") as f:
        f.write(data)
    return path


inc = ["-include", hv + "/linux/include/compat.h", "-I" + hv + "/linux/include"] if sys.platform != "darwin" else []
program = os.path.join(out, "kcload")
subprocess.run([sys.argv[1] if len(sys.argv) > 1 else "cc", "-std=gnu11", "-w", "-g", "-D_GNU_SOURCE", "-fsanitize=address,undefined", "-fno-sanitize=alignment", "-fno-sanitize-recover",
                *inc, "-isystem", hv + "/src/include", here + "/kcload.c", *glob.glob(hv + "/src/lib/firmware/kc*.c"), "-lpthread", "-o", program], check=True)


def load(path, fresh, most):
    env = dict(os.environ, ASAN_OPTIONS="detect_leaks=0", UVM_VMM_FRESH_MEMORY=fresh)
    memory, registers = os.path.join(out, "memory"), os.path.join(out, "registers")
    with open(registers, "w") as f:
        r = subprocess.run([program, path, "media=11111111-2222-3333-4444-555555555555", "serial=0", memory], stdout=f, stderr=subprocess.PIPE, env=env, universal_newlines=True)
    if r.returncode != 0:
        return r.returncode, r.stderr
    c = subprocess.run([sys.executable, here + "/kcload_check.py", path, memory, registers, str(most)], stdout=subprocess.PIPE, universal_newlines=True)
    return c.returncode, r.stderr + c.stdout


constants = {"b981012000": "b901012000", "b941011000": "b901011000", "b941010100": "b901010100"}
for fileset in (True, False):
    for how, taken in [(h, 1) for h in constants] + [("memset", 5), ("twice", 0), ("b981013000", 0)]:
        path = write("kernel", kernel(how, fileset))
        for fresh in "01":
            code, text = load(path, fresh, taken if fresh == "1" else 0)
            assert code == 0, text
            assert ("taken out" in text) == (fresh == "1" and taken > 0), text
            if fresh == "1":
                with open(os.path.join(out, "memory"), "rb") as f:
                    f.seek(0x201000)
                    now = f.read(len(pmap_init(how)))
                want = pmap_init(how)
                if how in constants:
                    want = want.replace(bytes.fromhex(how), bytes.fromhex(constants[how]))
                elif how == "memset":
                    want = want[:9] + bytes.fromhex("0f1f440000") + want[14:]
                assert now == want, (how, now.hex())
        print("%-28s %-10s good" % ("collection" if fileset else "one program with drivers", how))

for fileset in (True, False):
    path = write("kernel", kernel("memset", fileset))
    os.environ["UVM_VMM_NOT_LOADED"] = "com.apple.none,com.apple.wall"
    _, text = load(path, "0", 1)
    del os.environ["UVM_VMM_NOT_LOADED"]
    assert "1 bytes changed" in text and "com.apple.wall isn't loaded" in text and "com.apple.none has no key" in text, text
    with open(os.path.join(out, "memory"), "rb") as f:
        f.seek(0x301000)
        entries = f.read(0x1000).split(b"<key>CFBundleIdentifier</key>")
    assert [e.count(b"XppleSecurityExtension") for e in entries] == [0, 1, 0, 0] and b"".join(entries).count(b"AppleSecurityExtension") == 2, entries
print("%-28s %-10s good" % ("a security extension", "not loaded"))

for more, field in (({}, 0), ({"UVM_VMM_KILL_UNSIGNED": "1"}, 1), ({"UVM_VMM_SECURE": "1"}, 1)):
    os.environ.update({"UVM_VMM_CACHE_LATER": "1", **more})
    code, text = load(write("kernel", kernel("memset", True)), "0", 6)
    for name in ("UVM_VMM_CACHE_LATER", *more):
        del os.environ[name]
    assert "commands wait" not in text, text
    with open(os.path.join(out, "memory"), "rb") as f:
        f.seek(0x201A00)
        now = f.read(len(LOOKUP))
    assert [now[i] for i in (14, 21, 28)] == [field, 1, field], (more, now.hex())
print("%-28s %-10s good" % ("the shared region's map", "in place"))


def setter_called(*arguments):
    code = b""
    for a in arguments:
        code += b"\x90" * 11 + b"\xbe" + struct.pack("<I", a)
        code += b"\xe8" + struct.pack("<i", 0x100 - len(code) - 5)
    return code


for arguments, waits in (((1,), False), ((1, 1), False), ((1, 0), True)):
    os.environ["UVM_VMM_CACHE_LATER"] = "1"
    code, text = load(write("kernel", kernel("memset", True, setter_called(*arguments))), "0", 6)
    del os.environ["UVM_VMM_CACHE_LATER"]
    assert ("commands wait" in text) == waits, (arguments, text)
    with open(os.path.join(out, "memory"), "rb") as f:
        f.seek(0x201A00)
        now = f.read(21 * len(arguments))
    assert now == setter_called(*(0 for _ in arguments)), (arguments, now.hex())
    print("%-28s %-10s good" % ("the shared region's map", "%d call%s" % (len(arguments), "s"[len(arguments) < 2:])))

plain = kernel("memset", False)
archive = write("packed", packed(plain))
code, text = load(archive, "0", 0)
assert code == 1 and "unpack-kernel.py" in text, text
assert load(write("junk", b"\0" * 4096), "0", 0)[0] == 1
subprocess.run([sys.executable, UNPACK, archive, archive + ".out"], check=True)
with open(archive + ".out", "rb") as f:
    assert f.read() == plain
broken = bytearray(packed(plain))
broken[-1] ^= 1
assert subprocess.run([sys.executable, UNPACK, write("broken", broken), archive + ".no"], stderr=subprocess.DEVNULL).returncode == 1
print("%-28s %-10s good" % ("packed", "lzss"))
print("all good")
