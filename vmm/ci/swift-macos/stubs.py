#!/usr/bin/env python3
"""stubs.py OUT OBJECT...: linker stubs for the libraries of macOS that zig has none for, with the names that these objects use of them."""
import pathlib
import re
import subprocess
import sys

LIBRARIES = {
    "libobjc.A": r"_objc_|__objc_|_OBJC_(META)?CLASS_\$_NSObject$|_(class|sel|object|method|protocol)_|___objc_|_OBJC_EHTYPE",
    "libcompression": r"_compression_",
    "Security": r"_Sec|_kSec",
    "CoreFoundation": r"_CF|_kCF|___CF",
    "Foundation": r"_NS|_OBJC_(META)?CLASS_\$_NS(?!Object$)",
}
STUB = """--- !tapi-tbd
tbd-version: 4
targets: [ x86_64-macos, arm64-macos ]
install-name: '%s'
exports:
  - targets: [ x86_64-macos, arm64-macos ]
    symbols: [ %s ]
...
"""


def main(out, *objects):
    used = {line.split()[-1] for line in subprocess.run(["llvm-nm", "-u", *objects], check=True, capture_output=True, text=True).stdout.splitlines() if line and not line.endswith(":")}
    for name, pattern in LIBRARIES.items():
        symbols = sorted(s for s in used if re.match(pattern, s))
        used -= set(symbols)
        path = "/usr/lib/%s.dylib" % name if name.startswith("lib") else "/System/Library/Frameworks/%s.framework/Versions/%s/%s" % (name, "C" if name == "Foundation" else "A", name)
        home = pathlib.Path(out, name.split(".")[0] + ".tbd" if name.startswith("lib") else "%s.framework/%s.tbd" % (name, name))
        home.parent.mkdir(parents=True, exist_ok=True)
        home.write_text(STUB % (path, ", ".join("'%s'" % s for s in symbols)))


if __name__ == "__main__":
    main(*sys.argv[1:])
