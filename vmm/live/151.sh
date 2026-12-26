#now
# How the drivers' code lies in the kernel collection, to find room for netkey.py's second check; and which node the runner has.
python3 - <<'P'
import mmap, struct
f = open("vm/boot.kc", "rb"); m = mmap.mmap(f.fileno(), 0, prot=mmap.PROT_READ)
def cmds(h, w):
    at = h + 32
    for _ in range(struct.unpack_from("<I", m, h + 16)[0]):
        c, n = struct.unpack_from("<2I", m, at)
        if c == w: yield at
        at += n
n = 0
for at in cmds(0, 0x80000035):
    h, o = struct.unpack_from("<QI", m, at + 16); name = m[at + o:m.find(b"\0", at + o)].decode()
    if n < 4 or "family" in name.lower() or "kernel" in name or "crypto" in name:
        for s in cmds(h, 0x19):
            va, vs, fo, fs, mp, ip, ns, fl = struct.unpack_from("<4Q4I", m, s + 24); sn = m[s + 8:s + 24].rstrip(b"\0").decode()
            if "TEXT" in sn: print(name, sn, hex(va), hex(vs), hex(fo), hex(fs), mp, ip, "end:", m[fo + fs - 24:fo + fs + 40].hex(), "sections", [(m[s + 72 + 80 * k:s + 88 + 80 * k].rstrip(b"\0").decode(), hex(struct.unpack_from("<Q", m, s + 72 + 80 * k + 40)[0])) for k in range(ns)])
    n += 1
P
ls -d ~/actions-runner/cached/externals/node*/bin/node; for f in ~/actions-runner/cached/externals/node*/bin/node "$(command -v node)"; do codesign -dvv "$f" 2>&1 | grep -E "Executable|Authority|flags" | head -3; done
