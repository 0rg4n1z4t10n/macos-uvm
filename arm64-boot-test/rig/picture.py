"""What a screen's picture shows, in letters: picture.py FILE.png"""
import struct, subprocess, sys

small = sys.argv[1] + ".bmp"
subprocess.run(["sips", "-s", "format", "bmp", "-z", "48", "150", sys.argv[1], "--out", small], check=True, capture_output=True)
d = open(small, "rb").read()
start, w, h, bits = struct.unpack_from("<I", d, 10)[0], *struct.unpack_from("<ii", d, 18), struct.unpack_from("<H", d, 28)[0]
row, step = (w * bits // 8 + 3) & ~3, bits // 8
for y in range(abs(h)):
    at = start + (abs(h) - 1 - y if h > 0 else y) * row
    print("".join(" .:-=+*#%@"[min(9, sum(d[at + x * step:at + x * step + 3]) * 10 // 766)] for x in range(w)))
