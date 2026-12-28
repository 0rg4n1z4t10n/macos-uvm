#!/bin/bash
# lazy.sh: a program from linux/bin/clang names the right function in every stub helper, which only macOS 11 and older look at.
set -euo pipefail
cd "$(dirname "$0")/../.."; t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
printf '#include <stdio.h>\n#include <stdlib.h>\n#include <string.h>\nint main(int c, char **v) { char *s = strdup(v[0]); puts(s); free(s); return c - 1; }\n' > "$t/a.c"
clang -O1 -arch arm64 -mmacosx-version-min=11.0 -o "$t/a" "$t/a.c"
python3 linux/lazy.py "$t/a" --check
python3 -B - "$t/a" <<'P'
import struct, sys
sys.path.insert(0, "linux")
import lazy
d = bytearray(open(sys.argv[1], "rb").read())
found = list(lazy.places(d))
assert len(found) > 2 and len({o for _, o in found}) == len(found), found
for at, _ in found:
    struct.pack_into("<I", d, at, 0)
open(sys.argv[1], "wb").write(d)
P
if python3 linux/lazy.py "$t/a" --check; then echo "a file with 0 everywhere passed"; exit 1; fi
python3 linux/lazy.py "$t/a" && python3 linux/lazy.py "$t/a" --check
echo "stub helpers: right"
