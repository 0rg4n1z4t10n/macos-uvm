#!/bin/bash
# init.sh OUT: uvm-init and uvm-net for Apple silicon into the folder OUT, from vmm/guest (arm64e, which only a Mac can make). uvm-net is uvm-init
# with Apple's entitlement to name network cards. init.sh --key prints the checksum of their sources, under which linux/parts keeps them.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
if [ "$1" = --key ]; then
  cd "$here/../../vmm"
  LC_ALL=C; cat guest/*.[ch] guest/Makefile "$here/init-entitlements.plist" "$here/net-entitlements.plist" | sha256sum 2> /dev/null | cut -c1-16
  exit
fi
out=$(mkdir -p "$1" && cd "$1" && pwd)
make -s -C "$here/../../vmm/guest" build/uvm-init-arm64e
cp "$here/../../vmm/guest/build/uvm-init-arm64e" "$out/uvm-init"; strip "$out/uvm-init"; cp "$out/uvm-init" "$out/uvm-net"
codesign -s - --force --entitlements "$here/init-entitlements.plist" "$out/uvm-init"
codesign -s - --force --entitlements "$here/net-entitlements.plist" "$out/uvm-net"
