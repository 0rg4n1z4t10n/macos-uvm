#!/bin/bash
# mac.sh DMG OUT: checks on a Mac what linux/ made: our declarations against Apple's, and the disk image, signatures and window of DMG. Pictures and notes go to OUT.
set -uo pipefail
dmg=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
cd "$(dirname "$0")/../.." || exit 1
out=$2 bad=0 t=$(mktemp -d); mkdir -p "$out"
say() { echo "$*" | tee -a "$out/result.txt"; }
no() { bad=1; say "WRONG: $*"; }

python3 linux/check/values.py linux/include > "$t/values.m"
if clang -fobjc-arc -w -Wno-error -o "$t/values" "$t/values.m" -framework AppKit -framework Metal -framework IOSurface -framework Hypervisor 2> "$t/values.txt"; then
  "$t/values" > "$t/values.txt" && say "values: $(tail -1 "$t/values.txt")" || { cat "$t/values.txt"; no "some values aren't Apple's: $(tr '\n' ' ' < "$t/values.txt")"; }
else grep error: "$t/values.txt" | head; no "the list of values doesn't compile"; fi

code() { objdump -d --no-show-raw-insn "$1" | sed '1,/^Disassembly/d; s/^ *[0-9a-f]*: *//; s/0x[0-9a-f]* <\([^+>]*\)[^>]*>/<\1>/; s/^[0-9a-f]* </</; s/_block_invoke[._0-9]*>/_block_invoke>/g; /adrp/s/<.*//'; }
sed 's/\\/\\\\/g; s/"/\\"/g; s/.*/"&\\n"/' releases.json > "$t/releases.inc"; echo '@"",' > "$t/old-plans.inc"
for f in src/*.m src/vmm.c src/stamp.c src/probe.c src/aes.c gfx/gfx.m window/*.m window/where.c app/*.m; do
  arc=(); case $f in *.m) arc=(-fobjc-arc) ;; esac
  flags=(-arch arm64 -mmacosx-version-min=15.0 -I../vmm/hv/src/modern -Isrc -Iapp "-I$t" -O2 -w '-DVERSION="x"' ${arc[@]+"${arc[@]}"} -c "$f")
  clang "${flags[@]}" -o "$t/apple.o" && clang "${flags[@]}" -isystem linux/include -o "$t/ours.o" 2> "$t/log" || { grep error: "$t/log" | head -5; no "$f doesn't compile with our declarations on a Mac"; continue; }
  code "$t/apple.o" > "$t/apple.s"; code "$t/ours.o" > "$t/ours.s"
  if cmp -s "$t/apple.s" "$t/ours.s"; then say "$f: the same code"
  else no "$f: $(diff "$t/apple.s" "$t/ours.s" | grep -c '^[<>]') lines of code differ"; diff "$t/apple.s" "$t/ours.s" | head -300 > "$out/$(basename "$f").diff"; head -90 "$out/$(basename "$f").diff"; fi
done

hdiutil verify "$dmg" > "$t/log" 2>&1 || no "hdiutil verify: $(tail -3 "$t/log")"
at=$t/dmg; hdiutil attach -nobrowse -readonly -mountpoint "$at" "$dmg" > "$t/log" 2>&1 || {
  no "the disk image can't be opened: $(tail -3 "$t/log")"
  7z x -y -o"$t/7z" "$dmg" > "$t/log" 2>&1 && at="$t/7z/macOS Boot Test" || exit 1
}
app=$at/macOS\ Boot\ Test.app
codesign --verify --deep --strict --verbose=2 "$app" 2>&1 | tail -3 | tee -a "$out/result.txt"; codesign --verify --deep --strict "$app" || no "codesign --verify"
codesign -d --entitlements - "$app/Contents/Helpers/uvm-boot-test" 2>&1 | grep -q com.apple.security.hypervisor && say "the entitlement is there" || no "the entitlement is missing"
cp -R "$app" "$t/signed.app" && bash "$at/sign.sh" - "$t/signed.app" 2>&1 | tail -1 | tee -a "$out/result.txt" || no "sign.sh"
zip=${dmg%.dmg}.zip
if [ -f "$zip" ]; then
  ditto -x -k "$zip" "$t/zip" && in=$(ls -d "$t"/zip/macOS\ Boot\ Test*) && diff -r "$at" "$in" > "$t/log" 2>&1 && codesign --verify --deep --strict "$in/macOS Boot Test.app" && say "the zip holds the same" || no "the zip: $(head -3 "$t/log")"
fi
tool=$app/Contents/Helpers
"$tool/uvm-boot-test" plan > "$out/plan.txt" 2>&1 || no "uvm-boot-test plan"
"$tool/uvm-boot-test" probe > "$out/probe.txt" 2>&1; grep -q 0xfae9400f "$out/probe.txt" && say "the hypervisor answers as it does for our Mac builds" || no "probe"
"$tool/hostfs" > /dev/null 2>&1; [ $? -lt 126 ] || no "hostfs doesn't start"
# These carry entitlements that only the VM's macOS grants them; a normal Mac runs copies without.
codesign -d --entitlements - "$tool/uvm-windows" 2> /dev/null | grep -q hypervisor && no "the program behind a window may run a VM" || say "the program behind a window may not run a VM"
for p in uvm-draw uvm-window uvm-where hello; do cp "$tool/$p" "$t/$p" && codesign --force -s - "$t/$p" 2> /dev/null || no "$p can't be signed anew"; done
"$t/uvm-draw" metal > "$out/draw.txt" 2>&1; code=$?; [ $code -lt 128 ] && say "uvm-draw metal: $(grep -c ': right' "$out/draw.txt") right, $(grep -c ': WRONG' "$out/draw.txt") wrong" || say "NOT TESTED: uvm-draw metal ended with $code"
for p in uvm-window uvm-where hello; do
  "$t/$p" --ready > "$out/$p.txt" 2>&1 & pid=$!; sleep 3
  if kill $pid 2> /dev/null; then say "$p runs"; wait $pid 2> /dev/null
  else wait $pid; code=$?; if grep -q dyld "$out/$p.txt"; then no "$p doesn't start: $(head -3 "$out/$p.txt")"; elif [ $code -lt 128 ]; then say "$p ran and ended with $code"; else say "NOT TESTED: $p ended with $code"; fi; fi
done
"$app/Contents/MacOS/BootTest" --picture "$out/window.png" > "$out/window.txt" 2>&1 & pid=$!; for _ in $(seq 20); do kill -0 $pid 2> /dev/null || break; sleep 1; done; kill $pid 2> /dev/null
[ -s "$out/window.png" ] && say "the window opens" || no "the window: $(head -5 "$out/window.txt")"
if clang -fobjc-arc -w -I../vmm/hv/src/modern -o "$t/host" test/test_host.m window/host.m src/stamp.c -framework AppKit -framework QuartzCore -framework IOSurface -lcompression; then
  for how in "" --apart; do
    "$t/host" $how > "$out/host$how.txt" 2>&1; code=$?
    say "the host's side of windows $how: $(grep -c '^right' "$out/host$how.txt") right, $(grep -c '^WRONG' "$out/host$how.txt") wrong, ended with $code"
    grep -A3 '^WRONG' "$out/host$how.txt"; tail -5 "$out/host$how.txt"
  done
else no "test_host.m doesn't compile"; fi
df -h / | tail -1
hdiutil detach -quiet "$at" 2> /dev/null
[ $bad = 0 ] && say "all right" || say "not all right"
exit $bad
