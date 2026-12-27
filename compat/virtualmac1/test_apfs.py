"""LZVN streams with and without their end mark unpack to what went in."""
import random, struct, subprocess, sys, tempfile
import apfs

src, done = open(sys.executable, "rb").read(), 0
random.seed(1)
for i in range(300):
    a = random.randrange(len(src) - 4100)
    d = src[a:a + random.randrange(20, 4000)]
    with tempfile.NamedTemporaryFile() as f:
        f.write(d)
        f.flush()
        b = subprocess.run(["lzfse", "-encode", "-i", f.name], capture_output=True, check=True).stdout
    if b[:4] == b"bvxn":
        size, n = struct.unpack_from("<2I", b, 4)
        s = b[12:12 + n]
        assert apfs.lzvn(s, size) == d == apfs.lzvn(s[:-8], size)
        done += 1
print(done, "streams right")
assert done > 100
