#!/bin/bash
# The installed PKG on one of GitHub's Apple silicon Macs, as far as it goes without starting a VM (they have no nested
# virtualization): uvm and the arm64 parts as installed, an older uvm's image kept through the update, the base made by
# `uvm recovery base` from Apple's files, and a start that fails with a message that names its logs. OLD_IMAGE=REF: a
# bundle imported before the update that must still be there.
set -uo pipefail
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
P=/usr/local/libexec/macos-uvm/arm64
uvm --version
check "uvm is one program for both kinds of Mac ($(lipo -archs /usr/local/bin/uvm))" '[ "$(lipo -archs /usr/local/bin/uvm | tr " " "\n" | sort | tr "\n" " ")" = "arm64 x86_64 " ]'
check "uvm-start for Apple silicon is installed, arm64 ($(lipo -archs $P/uvm-start 2>&1))" 'lipo -archs "$P/uvm-start" | grep -qw arm64'
check "uvm-start is signed and has the hypervisor entitlement" 'codesign --verify "$P/uvm-start" && codesign -d --entitlements - "$P/uvm-start" 2>&1 | grep -q com.apple.security.hypervisor'
check "every arm64 part is signed" 'for f in "$P"/*; do [ -f "$f" ] || continue; file "$f" | grep -q Mach-O || continue; codesign --verify "$f" || exit 1; done'
check "nothing installed carries the quarantine flag" '! xattr -r -l /usr/local/bin/uvm "$P" 2> /dev/null | grep -q com.apple.quarantine'
check "uvm-start starts (its own check)" '"$P/uvm-start" --here'
uvm backends | tee backends.txt
check "uvm backends lists its own VMM as usable for arm64 images" 'grep -E "^vmm +arm64 +yes" backends.txt'
[ -z "${OLD_IMAGE:-}" ] || check "the image of the older uvm is still there ($OLD_IMAGE)" 'uvm images | grep -q "${OLD_IMAGE%%:*}" && uvm inspect "$OLD_IMAGE" > /dev/null'
t0=$(date +%s)
uvm recovery base 2>&1 | tee base.txt; st=${PIPESTATUS[0]}
check "uvm recovery base makes the base from Apple's files ($(( $(date +%s) - t0 )) s)" '[ $st = 0 ] && grep -q "^ready: uvm run" base.txt && uvm inspect recovery:arm64 | grep -q arm64-direct'
check "the base has room for what a VM writes (ROOM in its recipe)" 'grep -q "room 51200" "$HOME/Library/Application Support/macos-uvm/cache/bases/arm64-direct/base-recipe.txt"'
check "it said what it downloads before it did" 'grep -q "about 1.7 GB" base.txt || grep -q "took .* files" base.txt'
du -sh "$HOME/Library/Application Support/macos-uvm" 2> /dev/null | sed 's/^/INFO: uvm keeps /'
uvm run --rm recovery:arm64 -- /usr/bin/true > run.txt 2>&1; st=$?
sed 's/^/INFO: run: /' run.txt | tail -4
check "a start here fails (no nested virtualization) and names its logs (exit $st)" '[ $st != 0 ] && grep -q "logs are in" run.txt'
check "uvm images lists recovery:arm64 and rmi removes it" 'uvm images | grep -q "recovery" && uvm rmi recovery:arm64 > /dev/null && ! uvm images | grep -q "recovery *arm64"'
exit $fail
