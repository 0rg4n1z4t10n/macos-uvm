#!/bin/bash
# On the host Mac: its Command Line Tools with the SDK of the guest's macOS (15 unless given) into files/, without the parts for other uses.
set -euo pipefail
cd "$(dirname "$0")"
clt=/Library/Developer/CommandLineTools want=${1:-15}
[ -d "$clt/usr/bin" ] || { echo "no Command Line Tools here: xcode-select --install" >&2; exit 1; }
sdk=$(ls -d "$clt/SDKs/MacOSX$want".*sdk "$clt"/SDKs/MacOSX[0-9]*.sdk 2> /dev/null | while read -r d; do [ -L "$d" ] || echo "$d"; done | head -1)
rm -rf files; mkdir files
tar -C "$(dirname "$clt")" --exclude '*/usr/share/man' --exclude '*/Library/Developer/Frameworks' --exclude '*/usr/lib/swift/*os' -czf files/clt.tar.gz CommandLineTools/usr CommandLineTools/Library "CommandLineTools/SDKs/$(basename "$sdk")"
basename "$sdk" > files/sdk
ls -lh files
