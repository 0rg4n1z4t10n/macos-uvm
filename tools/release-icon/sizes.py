import io
import pathlib
import plistlib
import struct
import sys

sys.path += ["/usr/lib/python3/dist-packages"]
from PIL import Image, ImageChops, IcnsImagePlugin

at = pathlib.Path(sys.argv[1])
about = plistlib.loads((at / "Info.plist").read_bytes())
print("  ", {k: about.get(k) for k in ("CFBundleDisplayName", "CFBundleIconFile", "CFBundleIconName", "CFBundleShortVersionString", "LSMinimumSystemVersion")})
big = {}
for name in ("ProductPageIcon.icns", "InstallAssistant.icns"):
    f = at / "Resources" / name
    if not f.exists():
        print("  ", name, "isn't there")
        continue
    data, o, parts = f.read_bytes(), 8, []
    while o < len(data):
        kind, n = struct.unpack_from(">4sI", data, o)
        inside = data[o + 8:o + 16]
        how = "png" if inside[1:4] == b"PNG" else "jpeg2000" if b"jP" in inside or inside[:4] == b"\xff\x4f\xff\x51" else "argb" if inside[:4] == b"ARGB" else "packed"
        size = "%dx%d" % struct.unpack_from(">2I", data, o + 24) if how == "png" else ""
        parts.append(" ".join(filter(None, (kind.decode("mac-roman"), how, size, str(n - 8)))))
        o += n
    print("  ", name, len(data), "bytes:", ", ".join(parts))
    try:
        i = Image.open(io.BytesIO(data))
        i.size = max(i.info["sizes"], key=lambda s: s[0] * s[2])
        i.load()
        big[name] = i.convert("RGBA").resize((512, 512))
        a = big[name].getchannel("A")
        print("     biggest", i.size, "drawn within", a.point(lambda v: 255 * (v > 20)).getbbox(), "of 512, corner", big[name].getpixel((3, 3)))
    except Exception as x:
        print("     can't be read here:", repr(x)[:200])
if len(big) == 2:
    d = ImageChops.difference(*(Image.alpha_composite(Image.new("RGBA", (512, 512), "white"), i).convert("RGB") for i in big.values())).convert("L").point(lambda v: 255 * (v > 40))
    print("  ", "the two differ within", d.getbbox(), "by %.1f %% of the points" % (100 * d.histogram()[255] / 512 / 512))
for f in at.glob("Resources/*.car"):
    print("  ", f.name, f.stat().st_size)
