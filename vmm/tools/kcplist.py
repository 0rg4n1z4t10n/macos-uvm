#!/usr/bin/env python3
"""Print the prelink-info plist entries (IOKitPersonalities and other keys) of
the kexts whose bundle id contains one of the given words.
Usage: kcplist.py KC WORD..."""
import re, struct, sys

kc = open(sys.argv[1], "rb").read()
n = struct.unpack_from("<I", kc, 16)[0]
p = 32
info = None
for _ in range(n):
    cmd, size = struct.unpack_from("<II", kc, p)
    if cmd == 0x19 and kc[p + 8:p + 24].split(b"\0")[0] == b"__PRELINK_INFO":
        fileoff, filesize = struct.unpack_from("<QQ", kc, p + 40)
        info = kc[fileoff:fileoff + filesize].split(b"\0")[0].decode(errors="replace")
    p += size
if info is None:
    sys.exit("no __PRELINK_INFO")
for m in re.finditer(r"<key>CFBundleIdentifier</key>\s*<string[^>]*>([^<]+)</string>", info):
    if not any(w in m.group(1) for w in sys.argv[2:]):
        continue
    start = info.rfind("<dict>", 0, m.start())
    end = info.find("<key>CFBundleIdentifier</key><string>com.apple", m.end())
    print("=" * 20, m.group(1))
    print(info[max(0, start):min(m.start() + 6000, end if end > 0 else m.start() + 6000)])
