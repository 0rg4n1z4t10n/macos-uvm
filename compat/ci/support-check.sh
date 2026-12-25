#!/bin/bash
# support-check.sh BUILD: what the installer of a build of compat/test/plan.json holds for Intel. Nothing is kept.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
sudo mkdir -p /mnt/w; sudo chown "$(id -u)" /mnt/w; cd /mnt/w
url=$(jq -r --arg b "$1" '.[]|select(.build==$b)|.source.url' "$here/../test/plan.json")
python3 "$here/pkgcheck.py" "$url" save SharedSupport.dmg s.dmg || exit 1
7z x -y -os s.dmg > /dev/null; rm s.dmg
zip=$(find s -name '*.zip' -path '*MacSoftwareUpdate*' | head -1)
python3 -I - "$zip" <<'P'
import struct, sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
c = z.read("AssetData/Restore/BaseSystem.chunklist")
n, at = struct.unpack_from("<2Q", c, 12)
sizes = [struct.unpack_from("<I", c, at + 36 * i)[0] for i in range(n)]
print("chunk list: %d chunks, %d bytes" % (n, sum(sizes)))
folders = {}
for i in z.infolist():
    k = "/".join(i.filename.split("/")[:4]); a, b = folders.get(k, (0, 0)); folders[k] = a + 1, b + i.file_size
    if "payloadv2" in i.filename and "/payload." not in i.filename:
        print("%14d %s" % (i.file_size, i.filename))
for k, (a, b) in sorted(folders.items(), key=lambda x: -x[1][1])[:25]:
    print("FOLDER %6d files %14d bytes %s" % (a, b, k))
for n in ("AssetData/payloadv2/basesystem_patches/x86_64BaseSystem.dmg", "AssetData/usr/standalone/update/ramdisk/x86_64SURamDisk.dmg"):
    if n in z.namelist():
        with z.open(n) as f:
            b = f.read(4096)
        print(n)
        for i in list(range(0, 512, 32)):
            print("%04x %s %s" % (i, b[i:i + 32].hex(), "".join(chr(x) if 32 <= x < 127 else "." for x in b[i:i + 32])))
P
