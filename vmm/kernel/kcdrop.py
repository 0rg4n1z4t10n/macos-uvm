#!/usr/bin/env python3
"""Leave drivers out of a kernel collection without building one: kcdrop.py KC OUT --keep SET [--drop ID]...
The kernel knows a kext only from the property list in __PRELINK_INFO. This writes that list again with only the bundles in SET
(one id per line) and what they need, and without the --drop ones; the code of the others stays in the file, unused.
For collections that kcboot starts, where nothing checks the signature."""
import argparse, copy, struct, sys
import xml.etree.ElementTree as ET


def section(kc):
    """(file offset, size) of __PRELINK_INFO,__info"""
    at = 32
    for _ in range(struct.unpack_from("<I", kc, 16)[0]):
        cmd, size = struct.unpack_from("<2I", kc, at)
        if cmd == 0x19 and kc[at + 8:at + 24].rstrip(b"\0") == b"__PRELINK_INFO":
            for i in range(struct.unpack_from("<I", kc, at + 64)[0]):
                s = at + 72 + 80 * i
                if kc[s:s + 16].rstrip(b"\0") == b"__info":
                    length, off = struct.unpack_from("<QI", kc, s + 40)
                    return off, length
        at += size
    sys.exit("no __PRELINK_INFO,__info")


def resolve(e, ids):
    """E without references to values elsewhere in the list."""
    if "IDREF" in e.attrib:
        return copy.deepcopy(ids[e.attrib["IDREF"]])
    out = ET.Element(e.tag, {k: v for k, v in e.attrib.items() if k != "ID"})
    out.text = e.text if len(e) == 0 else None
    out.extend(resolve(x, ids) for x in e)
    if "ID" in e.attrib:
        ids[e.attrib["ID"]] = out
    return out


def get(d, key):
    it = iter(d)
    return next((v for k, v in zip(it, it) if k.text == key), None)


ap = argparse.ArgumentParser()
ap.add_argument("kc"), ap.add_argument("out")
ap.add_argument("--keep")
ap.add_argument("--drop", action="append", default=[])
args = ap.parse_args()
kc = bytearray(open(args.kc, "rb").read())
off, size = section(kc)
end = kc.find(b"\0", off, off + size)
root = ET.fromstring(bytes(kc[off:end if end >= 0 else off + size]))
info = resolve(root[0] if root.tag == "plist" else root, {})
kexts = get(info, "_PrelinkInfoDictionary")
names = [get(k, "CFBundleIdentifier").text for k in kexts]
keep = {l.split("#")[0].strip() for l in open(args.keep)} - {""} if args.keep else set(names)
for name in sorted(keep - set(names)):
    print("not in the collection: " + name)
by_name, todo = dict(zip(names, kexts)), list(keep) + [n for n in names if n.startswith(("com.apple.kpi.", "com.apple.kernel"))]
keep = set()
while todo:
    name = todo.pop()
    if name in keep or name not in by_name:
        continue
    keep.add(name)
    for key in ("OSBundleLibraries", "OSBundleLibraries_x86_64"):
        libraries = get(by_name[name], key)
        todo += [k.text for k in libraries[::2]] if libraries is not None else []
keep -= set(args.drop)
for name, kext in zip(names, list(kexts)):
    if name not in keep:
        kexts.remove(kext)
text = ET.tostring(info, encoding="unicode").encode()
if len(text) >= size:
    sys.exit("the new list doesn't fit: %d bytes, room for %d" % (len(text), size))
kc[off:off + size] = text.ljust(size, b"\0")
open(args.out, "wb").write(kc)
print("%d of %d bundles kept, %d KB of property lists instead of %d" % (len(kexts), len(names), len(text) >> 10, (end if end >= 0 else off + size) - off >> 10))
