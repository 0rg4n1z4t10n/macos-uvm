#!/bin/bash
# uvm-check.sh DIR [VERSION...]: uvm with compat/uvm-patches on this Intel Mac: builds it, runs its tests of the version list, then for each
# VERSION builds an image `from: recovery:VERSION` and runs a command in it. The VMM and the base tools are those of compat/uvm-vmm-ref.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd); mkdir -p "$1"; dir=$(cd "$1" && pwd); shift
bad=0
check() { if [ "$1" = 0 ]; then echo "PASS: $2"; else echo "FAIL: $2"; bad=1; fi; }
repo=https://github.com/0rg4n1z4t10n/macos-uvm.git src=$dir/uvm-src
if [ ! -d "$src" ]; then
  git init -q "$src" && cd "$src" && git fetch -q --depth 1 $repo "$(cat "$here/uvm-ref")" && git checkout -q FETCH_HEAD &&
    git fetch -q --depth 1 $repo "$(cat "$here/uvm-vmm-ref")" && rm -rf vmm && git checkout -q FETCH_HEAD -- vmm || exit 1
fi
cd "$src" && git checkout -q -f . && git clean -fdq && git apply --exclude='vmm/*' "$here"/uvm-patches/*.patch || exit 1
for p in "$here"/uvm-vmm-patches/*.patch; do git apply "$p" || exit 1; done
(make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$dir/hv.log" 2>&1; echo $? > "$dir/hv.code") &
swift build --build-tests > "$dir/build.log" 2>&1; code=$?
check $code "uvm and its tests compile"
[ $code = 0 ] || { grep -B2 -A6 "error:" "$dir/build.log" | head -60; exit 1; }
UVM_TEST_APPLE="11.0.1" swift test --skip-build --filter 'AppleUpdateTests|RecoveryCatalogTests' > "$dir/test.log" 2>&1; code=$?
check $code "its tests of the version list"; grep -E "error|Executed|bytes, " "$dir/test.log" | tail -12
wait; check "$(cat "$dir/hv.code")" "the VMM compiles"
clang -O2 -arch x86_64 -o vmm/ci/uvm-start vmm/tools/uvm-start.c; check $? "uvm-start compiles"
export UVM_HOME=$dir/home UVM_VMM_TREE=$src/vmm UVM_START=$src/vmm/ci/uvm-start UVM_VMM_CORE=$src/vmm/hv/build/uvm-vmm-core
uvm=$src/.build/debug/uvm
image=$(mktemp -d); say=$image/uvm.yaml
printf 'from: recovery:15.3.7\n' > "$say"; "$uvm" build -t local/none "$image" > "$dir/none.log" 2>&1; code=$?; tail -2 "$dir/none.log"
[ $code = 3 ] && grep -q "the nearest that uvm can fetch" "$dir/none.log"; check $? "a version that isn't there is refused with the nearest ones"
for v; do
  printf 'from: recovery:%s\ncpus: 4\nmemory: 4GiB\ndisk: 64MiB\nprovision:\n  - run: sw_vers -buildVersion > /Volumes/uvmdata/built || cat /System/Library/CoreServices/SystemVersion.plist > /Volumes/uvmdata/built\n' "$v" > "$say"
  t=$SECONDS; "$uvm" build -t "local/v$v" "$image" > "$dir/$v.log" 2>&1; code=$?; tail -12 "$dir/$v.log"; echo "INFO: build from recovery:$v took $((SECONDS - t)) s"
  check $code "an image from: recovery:$v"
  [ $code = 0 ] || { logs=$(sed -n 's/.*logs in \(\/.*\)$/\1/p' "$dir/$v.log" | tail -1)
    for f in "$logs"/attempt-1/* /tmp/uvm-$(id -u)/*/vmm.err; do [ -s "$f" ] || continue; echo "== ${f#"$logs"/}"; LC_ALL=C tr -cd '\11\12\40-\176' < "$f" | cut -c1-300 | head -c 5000; echo; done; continue; }
  t=$SECONDS; out=$("$uvm" run --rm "local/v$v" -- /bin/cat /System/Library/CoreServices/SystemVersion.plist /Volumes/uvmdata/built 2>&1); code=$?
  found=$(tr -d '\n\t' <<< "$out" | sed -E 's/.*ProductBuildVersion<\/key><string>([^<]*).*ProductVersion<\/key><string>([^<]*).*/\2 \1/' | cut -c1-200)
  echo "INFO: recovery:$v runs macOS $found, $((SECONDS - t)) s"
  [ $code = 0 ] && { case "$found" in "$v "*|*" $v") true ;; "$v".*) [[ $v =~ ^(10\.)?[0-9]+$ ]] ;; *) false ;; esac; }; check $? "a command in it, on the version asked for"
done
# The last version again, as if the user had brought it: as an installer of 10.13 to 10.15 holds it, then one image deeper as up to 10.12.
list=$(ls -t "$UVM_HOME"/cache/recovery/apple/download/*.chunklist 2> /dev/null | head -1) dmg=$(ls -t "$UVM_HOME"/cache/recovery/apple/*.dmg 2> /dev/null | head -1)
if [ -f "$list" ] && [ -n "$dmg" ]; then
  export UVM_HOME=$dir/home2; support="$dir/Install macOS Test.app/Contents/SharedSupport"; rm -rf "$UVM_HOME" "$dir/Install macOS Test.app"; mkdir -p "$support" "$dir/esd"
  cp -c "$dmg" "$support/BaseSystem.dmg"; cp "$list" "$support/BaseSystem.chunklist"
  t=$SECONDS; "$uvm" recovery add "$dir/Install macOS Test.app"; check $? "uvm recovery add with an installer ($((SECONDS - t)) s)"
  "$uvm" recovery ls | grep yes; check $? "uvm recovery ls shows it"
  rm -rf "$UVM_HOME" "$dir/esd"/*; mv "$support"/BaseSystem.* "$dir/esd/"; hdiutil create -quiet -fs HFS+ -srcfolder "$dir/esd" -format UDRO -o "$support/InstallESD.dmg"
  "$uvm" recovery add "$dir/Install macOS Test.app"; check $? "the same inside InstallESD.dmg"
  rm -rf "$UVM_HOME"; printf X | dd of="$dir/esd/BaseSystem.dmg" bs=1 seek=20000000 conv=notrunc 2> /dev/null
  "$uvm" recovery add "$dir/esd/BaseSystem.dmg" > "$dir/bad.log" 2>&1; code=$?; tail -1 "$dir/bad.log"; [ $code != 0 ] && [ -z "$(ls "$UVM_HOME"/cache/recovery/apple/*.dmg 2> /dev/null)" ]; check $? "a changed one is refused"
  rm -rf "$UVM_HOME" "$dir/esd" "$dir/Install macOS Test.app"
fi
exit $bad
