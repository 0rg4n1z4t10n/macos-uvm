"""The names of the fields in an encrypted archive's public header, with the start of the short ones."""
import struct, sys
with open(sys.argv[1], "rb") as f:
    magic, _, size = struct.unpack("<4sII", f.read(12))
    data = f.read(size)
print(magic.decode(), "header", size, "bytes")
while len(data) > 4:
    n = struct.unpack_from("<I", data)[0]
    name, _, value = data[4:n].partition(b"\0")
    print(f"field {name.decode()}: {len(value)} bytes" + (f", {value.decode(errors='replace')}" if value.startswith(b"http") or len(value) < 40 else ""))
    data = data[n:] if n else b""
