#!/usr/bin/env python3
"""names.py LIST: what the full system has of the pieces that the VM lacks. LIST is Apple's own list of its files, which comes with a restore image."""
import collections
import re
import sys

data = open(sys.argv[1], "rb").read()
at = min((i for i in (data.find(b"pbzx", 0, 200), data.find(b"pbze", 0, 200)) if i >= 0), default=-1)
print("starts with", data[:4], "size", len(data))
if at >= 0:
    import lzma
    import struct
    import liblzfse
    whole, p = [], at + 12
    while p + 16 <= len(data):
        full, size = struct.unpack(">QQ", data[p:p + 16])
        part = data[p + 16:p + 16 + size]
        if not size or len(part) != size:
            break
        whole.append(part if size == full else liblzfse.decompress(part) if part[:3] == b"bvx" else lzma.decompress(part))
        p += 16 + size
    data = b"".join(whole)
    print("unpacked", len(data), "starts with", data[:4])
text = data.decode("utf-8", "replace")
print("\n".join(text.splitlines()[:6])[:900])
sizes, folder, files = collections.Counter(), [], {}
for line in text.splitlines():
    line = line.strip()
    if not line or line[0] in "#/":
        continue
    if line == "..":
        folder = folder[:-1]
        continue
    name = line.split(" ", 1)[0].replace("\\040", " ")
    size = re.search(r"\bsize=(\d+)", line)
    path = name if "/" in name[1:] else "/".join(folder + [name])
    files[path.lstrip(".")] = int(size[1]) if size else 0
    if "type=dir" in line and "/" not in name[1:]:
        folder.append(name)
wanted = {
    "Rosetta": r"/usr/libexec/(rosetta|oah)|[Oo]ahd?\.|[Rr]osetta",
    "App Store": r"/App Store\.app/|AppStoreKit|/AppStoreDaemon|CommerceKit|appstoreagent|appstored|AppStoreComponents|AppStoreUI",
    "iOS apps": r"/System/iOSSupport/|UIKitSystem|/iOSAppInstall|MobileInstallation|/installd|InstallCoordination|appinstalld|/FairPlay",
    "InputAnalytics": r"InputAnalytics",
    "Accounts": r"AuthKit|/akd|AppleAccount|accountsd|/AppleMediaServices",
}
print(len(files), "files, %.1f GB" % (sum(files.values()) / 1e9))
for what, look in wanted.items():
    groups = collections.Counter()
    count = 0
    for path, size in files.items():
        if re.search(look, path):
            count += 1
            whole = re.match(r"(.*?\.(?:app|framework|bundle|xpc|appex|plist|dylib))(/|$)", path)
            groups[whole[1] if whole else path] += size
    print("==", what, count, "files, %.1f MB" % (sum(groups.values()) / 1e6))
    for name, size in groups.most_common(45):
        print("  %8.2f MB  %s" % (size / 1e6, name))
