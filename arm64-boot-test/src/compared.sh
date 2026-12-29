#!/bin/bash
# Makes compared.h from compared.c with zig 0.15.2 (python3 -m pip install ziglang==0.15.2).
set -euo pipefail
cd "$(dirname "$0")"
zig=$(python3 -c 'import os, ziglang; print(os.path.dirname(ziglang.__file__))')/zig
o=$(mktemp)
"$zig" cc -target aarch64-freestanding-none -mcpu=generic-neon-fp_armv8+reserve_x18 -Os -fno-stack-protector -fomit-frame-pointer -c compared.c -o "$o"
python3 - "$o" > compared.h <<'P'
import struct, sys
d = open(sys.argv[1], "rb").read()
at, count, names = struct.unpack_from("<Q", d, 40)[0], *struct.unpack_from("<HH", d, 60)
s = [struct.unpack_from("<IIQQQQIIQQ", d, at + 64 * i) for i in range(count)]
text = lambda t, x: d[s[t][4] + x:].split(b"\0")[0].decode()
symbols = next(i for i, x in enumerate(s) if x[1] == 2)
print("/* Made by compared.sh from compared.c. */")
for section, name in ("__TEXT,__page", "page_code"), ("__TEXT,__append", "append_code"):
    code = next(i for i, x in enumerate(s) if text(names, x[0]) == section)
    w = list(struct.unpack_from("<%dI" % (s[code][5] // 4), d, s[code][4]))
    for x in s:
        if x[1] != 4 or x[7] != code: continue
        for i in range(x[5] // 24):
            place, info, more = struct.unpack_from("<QQq", d, x[4] + 24 * i)
            _, _, _, where, value, _ = struct.unpack_from("<IBBHQQ", d, s[symbols][4] + 24 * (info >> 32))
            assert info & 0xffffffff in (282, 283) and where == code, "the code has to stand anywhere"
            w[place // 4] |= (value + more - place) // 4 & 0x3ffffff
    if section == "__TEXT,__append":
        start = next(struct.unpack_from("<IBBHQQ", d, s[symbols][4] + i)[4] // 4 for i in range(0, s[symbols][5], 24) if text(s[symbols][6], struct.unpack_from("<I", d, s[symbols][4] + i)[0]) == "appended")
        print("enum { APPENDED = %d }; /* where append_code begins */" % start)
    print("static const uint32_t %s[] = {" % name)
    for i in range(0, len(w), 12):
        print("    " + " ".join("0x%08x," % x for x in w[i:i + 12]))
    print("};")
P
rm "$o"
