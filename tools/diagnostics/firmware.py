#!/usr/bin/env python3
"""firmware.py OUT GUID: one file of a Mac's own firmware, taken from the newest package with Apple's firmware updates in the catalog of the older Software Update.
Apple Diagnostics reads the font of its windows from the firmware; a VM's firmware has none."""
import importlib.util
import lzma
import pathlib
import plistlib
import subprocess
import sys
import tempfile
import uuid

spec = importlib.util.spec_from_file_location("index", pathlib.Path(__file__).resolve().parents[1] / "apple-index/apple-index.py")
index = importlib.util.module_from_spec(spec)
spec.loader.exec_module(index)
LZMA = uuid.UUID("EE4E5898-3914-4259-9D6E-DC7BD79403CF").bytes_le


def layers(data, depth=0):
    """A firmware image and everything that is packed with LZMA in it."""
    yield data
    at = data.find(LZMA)
    while at >= 0 and depth < 4:
        start = at - 4 + int.from_bytes(data[at + 16:at + 18], "little")
        try:
            yield from layers(lzma.LZMADecompressor(lzma.FORMAT_ALONE).decompress(data[start:start + int.from_bytes(data[at - 4:at - 1], "little")]), depth + 1)
        except (lzma.LZMAError, EOFError):
            pass
        at = data.find(LZMA, at + 16)


def sections(data, name):
    """The raw sections of the file NAME."""
    at = data.find(name)
    while at >= 0:
        size = int.from_bytes(data[at + 20:at + 23], "little")
        if 28 < size <= len(data) - at:
            part = at + 24
            while part + 4 <= at + size:
                length = int.from_bytes(data[part:part + 3], "little")
                if length < 4:
                    break
                yield data[part + 3], data[part + 4:part + length]
                part += length + 3 & ~3 if at % 4 == 0 else length
        at = data.find(name, at + 16)


def packages():
    products = plistlib.loads(index.get(index.CATALOG % index.OLD))["Products"].values()
    found = [(p["PostDate"], q["URL"], q["Size"]) for p in products for q in p.get("Packages", []) if q["URL"].endswith("FirmwareUpdate.pkg")]
    return sorted(found, reverse=True)


def main():
    out, name = pathlib.Path(sys.argv[1]), uuid.UUID(sys.argv[2]).bytes_le
    for date, url, size in packages()[:3]:
        print("firmware.py:", date, size, url)
        with tempfile.TemporaryDirectory() as d:
            package = pathlib.Path(d) / "firmware.pkg"
            package.write_bytes(index.get(index.secure(url), timeout=300))
            xar = pathlib.Path(__file__).resolve().parents[2] / "intel-guests/recovery/xarsig.sh"
            subprocess.run(["bash", str(xar), str(package)], check=True)
            subprocess.run(["bsdtar", "-xf", str(package), "-C", d], check=True)
            for inner in [p for p in pathlib.Path(d).rglob("*") if p.name in ("Scripts", "Payload") and p.is_file()]:
                (to := inner.with_name(inner.name + ".d")).mkdir()
                subprocess.run(["bsdtar", "-xf", str(inner), "-C", str(to)])
            images = sorted((p for p in pathlib.Path(d).rglob("*") if p.is_file() and p.suffix in (".fd", ".scap", ".efi", ".bin", ".rom")), key=lambda p: p.name, reverse=True)
            print("firmware.py: %d images, %s" % (len(images), ", ".join(p.name for p in images)[:1500]))
            for p in images:
                for layer in layers(p.read_bytes()):
                    for kind, part in sections(layer, name):
                        print("firmware.py: %s, section type %x, %d bytes, starts with %r" % (p.name, kind, len(part), part[:8]))
                        if kind == 0x19 and not out.exists():
                            out.write_bytes(part)
                if out.exists():
                    return
    sys.exit("firmware.py: no such file in Apple's firmware")


if __name__ == "__main__":
    main()
