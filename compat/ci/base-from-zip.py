#!/usr/bin/env python3
"""base-from-zip.py ZIP [OUT]: the recovery system for Intel in the update that an installer carries (com_apple_MobileAsset_MacSoftwareUpdate/*.zip).
Without OUT it only says which file that is. Checked against its chunk list's SHA-256 values when the list is beside it."""
import hashlib, plistlib, struct, sys, zipfile

z = zipfile.ZipFile(sys.argv[1])
sizes = {i.filename: i for i in z.infolist()}
images = [n for n in sizes if n.endswith((".dmg", ".dmg.aea", ".chunklist", "BuildManifest.plist"))]
name = next((n for n in images if n.endswith("/BaseSystem.dmg")), None)
if not name:
    for m in (n for n in images if n.endswith("BuildManifest.plist")):
        for i in plistlib.loads(z.read(m))["BuildIdentities"]:
            path = i["Manifest"].get("BaseSystem", {}).get("Info", {}).get("Path")
            hit = [n for n in images if path and n.endswith("/" + path)]
            print("manifest: %s %s %s" % (i.get("Info", {}).get("DeviceClass"), path, hit or "not in the zip"))
            name = name or (hit[0] if hit else None)
for n in images:
    print("%14d %6d %d %s" % (sizes[n].file_size, sizes[n].header_offset >> 20, sizes[n].compress_type, n))
if not name:
    sys.exit("no recovery system in this zip")
print("recovery system: %s, %d bytes" % (name, sizes[name].file_size))
if len(sys.argv) < 3:
    sys.exit()
want = []
if name[:-4] + ".chunklist" in sizes:
    c = z.read(name[:-4] + ".chunklist")
    count, at = struct.unpack_from("<2Q", c, 12)
    want = [struct.unpack_from("<I32s", c, at + 36 * i) for i in range(count)]
with z.open(name) as f, open(sys.argv[2], "wb") as out:
    for size, digest in want or iter(lambda: (1 << 20, None), 0):
        b = f.read(size)
        if not b:
            break
        if digest and hashlib.sha256(b).digest() != digest:
            sys.exit("the recovery system doesn't match its chunk list")
        out.write(b)
print("written, %s" % ("%d chunks match" % len(want) if want else "no chunk list"))
