#!/bin/bash
# chromium.sh BINARY OFFSET...: on Linux, the machine code and the strings around the places where Playwright's Chromium ends itself in recovery.
command -v llvm-objdump > /dev/null || { sudo apt-get install -qq llvm > /dev/null; PATH=$PATH:$(ls -d /usr/lib/llvm-*/bin | tail -1); }
b=$1; shift
base=$(llvm-objdump --macho --private-headers "$b" | awk '/segname __TEXT/ {t = 1} t && /vmaddr/ {print $2; exit}')
for o in "$@"; do a=$((base + o)); echo "== $o"; llvm-objdump -d --no-show-raw-insn --start-address=$((a - 420)) --stop-address=$((a + 60)) "$b" | tail -n +5 | cut -c1-200; done
