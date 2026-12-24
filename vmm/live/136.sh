#now
# Where the network driver checks its entitlement, as addresses and the bytes after the reference: netkey.py replaces the name it asks for, which locks configd out after a hand-over to launchd.
python3 - <<'P'
import mmap, struct
f = open("vm/boot.kc", "rb"); m = mmap.mmap(f.fileno(), 0, prot=mmap.PROT_READ)
n = struct.unpack_from("<I", m, 16)[0]; at = 32; segs = []
for _ in range(n):
    c, size = struct.unpack_from("<2I", m, at)
    if c == 0x19:
        name = m[at + 8:at + 24].rstrip(b"\0").decode(); segs.append((name,) + struct.unpack_from("<4Q", m, at + 24))
    at += size
print(segs)
va = lambda off: next(a + off - o for _, a, vs, o, fs in segs if o <= off < o + fs)
for key in (b"com.apple.networking.ionetworkstack.user-client\0", b"com.apple.security.uvm-names-network-interfaces\0"):
    s = -1
    while (s := m.find(key, s + 1)) >= 0:
        t = va(s); print(key[:-1].decode(), hex(s), hex(t))
        for name, a, vs, o, fs in segs:
            data = m[o:o + fs]
            for op in (b"\x48\x8d\x35", b"\x48\x8d\x3d", b"\x48\x8d\x15"):
                i = -1
                while (i := data.find(op, i + 1)) >= 0:
                    if a + i + 7 + struct.unpack_from("<i", data, i + 3)[0] == t: print("  used at", hex(a + i), name, data[i - 32:i].hex(), data[i:i + 96].hex())
P
