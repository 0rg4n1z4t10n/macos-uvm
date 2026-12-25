#!/bin/bash
# support-check.sh BUILD: does Apple's file of a build of compat/test/plan.json give a whole recovery system for Intel?
# support-check.sh ADDRESS: the same for a whole update that isn't in the plan.
# support-check.sh service-MAJOR: which build does Apple's recovery service give for a major version today?
# Prints the version, the build and the SHA-256 of BaseSystem.dmg, by which uvm names a base. Nothing is kept.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
w=${WORK:-/mnt/w}; sudo mkdir -p "$w"; sudo chown "$(id -u)" "$w"; cd "$w" || exit 1; rm -rf ./*
case $1 in
  service-*)
    # The boards that uvm asks with (Sources/UVMCore/AppleRecovery.swift): BOARD SERIAL OS
    set -- "$1" $(awk -v m="${1#service-}" '$1 == m {print $2, $3, $4}' <<'BOARDS'
11 Mac-2BD1B31983FE1663 00000000000000000 default
12 Mac-E43C1C25D4880AD6 00000000000000000 default
13 Mac-B4831CEBD52A0C4C 00000000000000000 default
14 Mac-827FAC58A8FDFA22 00000000000000000 default
15 Mac-7BA5B2D9E42DDD94 00000000000000000 default
26 Mac-CFF7D910A743CAAF 00000000000000000 latest
BOARDS
    )
    source=$(jq -n --arg b "$2" --arg m "$3" --arg o "$4" '{kind: "recovery", board: $b, mlb: $m, os: $o}') ;;
  https://*) source=$(jq -n --arg u "$1" '{kind: "update", url: $u}') ;;
  *) source=$(jq -c --arg b "$1" '.[]|select(.build==$b)|.source' "$here/../test/plan.json") ;;
esac
url=$(jq -r '.url // ""' <<< "$source")
time case $url in
  "") python3 "$here/fetch.py" --board "$(jq -r .board <<< "$source")" --mlb "$(jq -r '.mlb // ""' <<< "$source")" --os "$(jq -r '.os // ""' <<< "$source")" - . && mv recovery.dmg base.dmg ;;
  *.zip) python3 -I "$here/base-from-zip.py" "$url" base.dmg ;;
  *)
    python3 "$here/pkgcheck.py" "$url" save SharedSupport.dmg s.dmg || exit 1
    7z x -y -os s.dmg > /dev/null; rm s.dmg
    python3 -I "$here/base-from-zip.py" "$(find s -name '*.zip' -path '*MacSoftwareUpdate*' | head -1)" base.dmg && rm -rf s ;;
esac
[ -s base.dmg ] || exit 1
sha=$(sha256sum base.dmg | cut -d' ' -f1); size=$(stat -c %s base.dmg)
dmg2img base.dmg raw | tail -2; 7z l raw > list; grep -m2 -E "^Type" list; grep -E "/SystemVersion.plist$|BootKernelExtensions.kc$" list
plist=$(grep -E "CoreServices/SystemVersion.plist$" list | head -1 | cut -c54-)
[ -n "$plist" ] || { part=$(ls -S *.hfs *.apfs 2> /dev/null | head -1); [ -n "$part" ] || { 7z x -y raw > /dev/null; part=$(ls -S | grep -v -x -e raw -e base.dmg -e list | head -1); }; 7z l "$part" > list; plist=$(grep -E "CoreServices/SystemVersion.plist$" list | head -1 | cut -c54-); set -- "$1" "$part"; }
is=$(7z x -so "$([ -s "${2:-}" ] && echo "$2" || echo raw)" "$plist" 2> /dev/null | tr -d '\n\t' | sed -E 's/.*ProductBuildVersion<\/key><string>([^<]*).*ProductVersion<\/key><string>([^<]*).*/\2 \1/')
echo "FILE $1: macOS $is, $size bytes, sha256 $sha"
[ -s raw ]
