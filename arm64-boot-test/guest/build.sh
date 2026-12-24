#!/bin/bash
# Builds uvm-init, uvm-net and, for this Mac, hostfs into the folder $1.
# uvm-net is uvm-init with Apple's entitlement to name network cards. The guest accepts it because its hash is in the trust cache.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$(mkdir -p "$1" && cd "$1" && pwd)
"$here/get.sh"; cd "$here/../build/guest/vmm"
make -s -C guest build/uvm-init-arm64
cp guest/build/uvm-init-arm64 "$out/uvm-init"; strip "$out/uvm-init"; cp "$out/uvm-init" "$out/uvm-net"
codesign -s - --force "$out/uvm-init"
codesign -s - --force --entitlements "$here/net-entitlements.plist" "$out/uvm-net"
clang -O2 -Wall -arch "${2:-$(uname -m)}" -mmacosx-version-min=15.0 -o "$out/hostfs" hostbase/hostfs.c
codesign -s - --force --options runtime "$out/hostfs"
