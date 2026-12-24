"""Names of the drivers in a kernel collection."""
import struct, sys
k = open(sys.argv[1], "rb").read()
n, at, names = struct.unpack_from("<I", k, 16)[0], 32, []
for _ in range(n):
    c, size = struct.unpack_from("<II", k, at)
    if c == 0x80000035:
        s = at + struct.unpack_from("<I", k, at + 24)[0]
        names.append(k[s:k.index(b"\0", s)].decode())
    at += size
print(len(names), "drivers:", " ".join(x.replace("com.apple.", "") for x in names))
