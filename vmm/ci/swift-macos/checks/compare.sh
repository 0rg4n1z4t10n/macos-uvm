#!/bin/bash
# The half of our Foundation that needs no macOS, on Linux, against the open source one that comes with Swift there. Prints what differs.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
for f in Values Text; do sed 's/^import Darwin$/import Glibc/' "$here/../foundation/$f.swift" > "$f.swift"; done
echo '@_exported import FoundationEssentials' > All.swift
swiftc -swift-version 5 -O -wmo -parse-as-library -module-name Small -emit-module -emit-object All.swift Values.swift Text.swift -o Small.o
swiftc -swift-version 5 -D OURS_ON_LINUX -I . "$here/main.swift" Small.o -lFoundationEssentials -o ours
swiftc -swift-version 5 "$here/main.swift" -o real
./ours > ours.txt || echo "ours ended with $?"
./real > real.txt || echo "the real one ended with $?"
{ diff real.txt ours.txt && echo "all $(wc -l < ours.txt) lines alike"; } || true
swiftc -swift-version 5 -D ALL_ON_LINUX "$here/main.swift" -o all && "$here/run.sh" ./all | tail -n +"$(($(wc -l < real.txt) + 1))"
