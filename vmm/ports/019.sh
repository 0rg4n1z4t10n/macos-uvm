# Which of the driver's functions compare or set numbers near 128, the most pages one request seems to hold. Names and numbers only.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; python3 -m venv ve > /dev/null && ve/bin/pip -q install capstone 2>&1 | tail -1
cat > near.py <<'P'
import mmap, struct, sys, re, subprocess
from capstone import Cs, CS_ARCH_X86, CS_MODE_64
from capstone.x86 import X86_OP_IMM
f = open("/System/Library/KernelCollections/BootKernelExtensions.kc", "rb"); m = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
def cmds(at):
    n = struct.unpack_from("<I", m, at + 16)[0]; p = at + 32
    for _ in range(n):
        c, s = struct.unpack_from("<II", m, p); yield c, p; p += s
for c, p in cmds(0):
    if c != 0x80000035: continue
    va, off, name = struct.unpack_from("<QQI", m, p + 8); name = m[p + name:m.find(b"\0", p + name)].decode()
    if name == "com.apple.driver.AppleVirtIO": break
syms = []
for c2, q in cmds(off):
    if c2 == 2:
        so, ns, st = struct.unpack_from("<III", m, q + 8)
        for i in range(ns):
            sx, ty, _, _, val = struct.unpack_from("<IBBHQ", m, so + 16 * i)
            if val and not ty & 0xe0: syms.append((val, m[st + sx:m.find(b"\0", st + sx)].decode()))
    if c2 == 0x19:
        for i in range(struct.unpack_from("<I", m, q + 64)[0]):
            s = q + 72 + 80 * i
            if m[s:s + 16].rstrip(b"\0") == b"__text": text = struct.unpack_from("<QQI", m, s + 32)
syms = sorted(set(syms)); syms = [x for x in syms if text[0] <= x[0] < text[0] + text[1]]
md = Cs(CS_ARCH_X86, CS_MODE_64); md.detail = True
names = subprocess.run(["c++filt"], input="\n".join(x[1] for x in syms), capture_output=True, text=True).stdout.split("\n")
fs = [(a, b[0] if i + 1 < len(syms) else text[0] + text[1], n) for i, ((a, _), n) in enumerate(zip(syms, names)) for b in [syms[i + 1] if i + 1 < len(syms) else (text[0] + text[1],)]]
for a, e, n in fs:
    if not re.search(r"FS|Queue|Virt[a-z]*Device|Transaction|PCI", n): continue
    got = []
    for ins in md.disasm(m[text[2] + a - text[0]:text[2] + e - text[0]], a):
        for o in ins.operands:
            if o.type == X86_OP_IMM and ins.mnemonic[:1] != "j" and ins.mnemonic != "call" and (0x7a <= o.imm <= 0x82 or o.imm in (0x100, 0x200, 0x400, 0x800, 0xe00002c2, -0x1ffffd3e, 0x16)):
                got.append("%s %#x" % (ins.mnemonic, o.imm & 0xffffffff))
    if got: print(n[:110], "|", ", ".join(got[:8]))
print("== names"); print("\n".join(n[:120] for _, _, n in fs if re.search(r"FS_FuseOps|FSTransaction|FSDevice|VirtIOQueue|VirtQueue", n)))
P
ve/bin/python near.py | head -330
dd if=/dev/urandom of=share/large bs=1048576 count=20 2> /dev/null; k=g
guest $k "cd /private/tmp/s; time cp large t/large2; ls -l t/large2; cat large > t/large3; ls -l t/large3; tar -c large | tar -x -C t; ls -l t/large" 2>&1
