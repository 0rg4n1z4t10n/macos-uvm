#!/bin/bash
# chromium.sh BINARY OFFSET...: on Linux, the Intel machine code of Chromium or Chrome from each OFFSET on, with the texts that it names.
command -v llvm-objdump > /dev/null || { sudo apt-get install -qq llvm > /dev/null; PATH=$PATH:$(ls -d /usr/lib/llvm-*/bin | tail -1); }
b=$1; shift
if llvm-lipo -info "$b" 2> /dev/null | grep -q "x86_64 arm64\|arm64 x86_64"; then llvm-lipo "$b" -thin x86_64 -output "${RUNNER_TEMP:-/tmp}/thin"; b=${RUNNER_TEMP:-/tmp}/thin; fi
base=$(llvm-objdump --macho --private-headers "$b" | awk '/segname __TEXT/ {t = 1} t && /vmaddr/ {print $2; exit}')
for o in "$@"; do
  a=$((base + o)); echo "== $o"
  llvm-objdump -d --no-show-raw-insn --start-address=$a --stop-address=$((a + 900)) "$b" | tail -n +5 | cut -c1-160 | python3 -I -c '
import re, sys
data = open(sys.argv[1], "rb").read()
for line in sys.stdin:
    line = line.rstrip()
    m = re.search(r"leaq.*## (0x[0-9a-f]+)", line)
    if m:
        at = int(m.group(1), 16) - int(sys.argv[2], 0)
        text = data[at:at + 80].split(b"\0")[0] if 0 < at < len(data) else b""
        if len(text) > 3 and all(31 < c < 127 for c in text):
            line += "   \"%s\"" % text.decode()
    print(line)' "$b" "$base"
done
