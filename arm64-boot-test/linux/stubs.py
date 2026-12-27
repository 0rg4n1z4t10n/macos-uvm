#!/usr/bin/env python3
"""stubs.py SYMBOLS OUT: a linker stub for each of Apple's libraries in SYMBOLS, with only the names that are listed there."""
import pathlib
import sys

VERSION_C = {"AppKit", "Foundation"}
STUB = """--- !tapi-tbd
tbd-version: 4
targets: [ arm64-macos ]
install-name: '%s'
exports:
  - targets: [ arm64-macos ]
    symbols: [ %s ]
...
"""


def main(listing, out):
    libraries, name = {}, None
    for line in pathlib.Path(listing).read_text().splitlines():
        if line.startswith(" "):
            libraries[name] += line.split()
        elif line and not line.startswith("#"):
            name = line
            libraries[name] = []
    for name, symbols in libraries.items():
        if name.startswith("lib"):
            home, path = pathlib.Path(out, name + ".tbd"), "/usr/lib/%s.dylib" % {"libobjc": "libobjc.A", "libsandbox": "libsandbox.1"}.get(name, name)
        else:
            home = pathlib.Path(out, name + ".framework", name + ".tbd")
            path = "/System/Library/Frameworks/%s.framework/Versions/%s/%s" % (name, "C" if name in VERSION_C else "A", name)
        home.parent.mkdir(parents=True, exist_ok=True)
        home.write_text(STUB % (path, ", ".join("'%s'" % s for s in symbols)))


if __name__ == "__main__":
    main(*sys.argv[1:])
