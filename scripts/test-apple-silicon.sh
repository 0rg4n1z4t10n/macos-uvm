#!/bin/bash
# Test of the installed PKG on an Apple silicon Mac: builds the recovery example as an arm64 image, runs commands in
# it, starts it in the background, uses exec and cp, checks its layer, stops it, and removes what it made except the base.
# It asks nothing. Logs stay in the folder it prints.
set -uo pipefail
store="${UVM_HOME:-$HOME/Library/Application Support/macos-uvm}"
base="$store/cache/bases/arm64"
img=local/apple-silicon-test
name=as-test
logs=$(mktemp -d /tmp/uvm-apple-silicon-test.XXXXXX)
cd "$logs" || exit 1

if [ -f "$base/base.img" ]; then
  download="nothing: the base in $base is already made (if uvm's guest programs changed, it is made again from the files kept there)"
else
  download="1.7 GB from Apple, once (parts of Apple's macOS 27.3.1 restore image), into $base"
fi
cat <<EOF
This test downloads $download.
It changes this Mac as follows:
  - the Apple silicon base is made in $base: about 5.4 GB with the download, kept for later runs
    (delete that folder to get the space back); no administrator password is needed
  - the image $img is built (a 1 GB layer) and run, also as the instance $name with an 8 GB work disk
    that takes only the space written to it; all of them are removed at the end, with the build's step cache
  - logs go to $logs
EOF

fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
now() { perl -MTime::HiRes=time -e 'printf "%.3f", time'; }
since() { perl -e 'printf "%.1f", $ARGV[1] - $ARGV[0]' "$1" "$(now)"; }

[ "$(uname -m)" = arm64 ] || { echo "this test is for Apple silicon Macs"; exit 1; }
uvm --version
sw_vers -productVersion
uvm backends | tee backends.log
check "the vmm backend runs arm64 images here" 'grep -E "^vmm +arm64 +yes" backends.log > /dev/null'

uvm rm -f "$name" > /dev/null 2>&1
uvm rmi "$img" > /dev/null 2>&1
t0=$(now)
uvm build --no-cache --example recovery -t "$img" 2>&1 | tee build.log; st=${PIPESTATUS[0]}
check "build ($(since "$t0") s)" '[ $st = 0 ]'
check "the base's download and size were told before it started" 'grep -q -e "downloads 1.7 GB" -e "checking the Apple silicon base" build.log'
uvm inspect "$img" > inspect.log 2>&1
check "the image is arm64" 'grep -E -q "\"arch\" *: *\"arm64\"" inspect.log'

t0=$(now)
out=$(uvm run --rm --timing "$img" -- /Volumes/uvmdata/bin/hello.sh 7 2>&1); st=$?
echo "$out" | tee run.log
check "run COMMAND: exit code 7 comes back ($(since "$t0") s)" '[ $st = 7 ]'
check "run COMMAND: the guest is arm64 macOS" 'grep -q "hello from macOS .*arm64" <<< "$out"'
out=$(uvm run --rm "$img" -- hello.sh 5 2>&1); st=$?
echo "$out"
check "the layer's bin folder is on PATH" '[ $st = 5 ] && grep -q "hello from macOS" <<< "$out"'
out=$(uvm run --rm "$img" -- cat /Volumes/uvmdata/built.txt 2>&1); st=$?
echo "$out"
check "the build step's file is in the layer" '[ $st = 0 ] && grep -q "hello from macOS" <<< "$out"'
out=$(printf 'echo shell-$((6*7))\nexit 3\n' | uvm run --rm "$img" -- /bin/bash 2>&1); st=$?
echo "$out"
check "stdin reaches the command" '[ $st = 3 ] && grep -q "shell-42" <<< "$out"'

t0=$(now)
uvm run -d --name "$name" "$img"; st=$?
check "run -d ($(since "$t0") s)" '[ $st = 0 ]'
out=$(uvm exec "$name" -- uname -m 2>&1); st=$?
check "exec: $out" '[ $st = 0 ] && [ "$out" = arm64 ]'
echo "copied-in-$$" > cp-in.txt
uvm cp cp-in.txt "$name:/Volumes/uvmwork/cp-in.txt"; st=$?
out=$(uvm exec "$name" -- cat /Volumes/uvmwork/cp-in.txt 2>&1)
check "cp into the instance's work disk, read back with exec" '[ $st = 0 ] && [ "$out" = "copied-in-$$" ]'
uvm cp "$name:/Volumes/uvmdata/built.txt" cp-out.txt; st=$?
check "cp out of the layer" '[ $st = 0 ] && grep -q "hello from macOS" cp-out.txt'
out=$(uvm exec "$name" -- /bin/sh -c 'touch /Volumes/uvmdata/x' 2>&1); st=$?
check "the layer is read-only in the instance" '[ $st != 0 ]'
t0=$(now)
uvm stop "$name"; st=$?
check "stop ($(since "$t0") s)" '[ $st = 0 ]'
uvm ls
uvm rm "$name"

uvm push --dry-run "$img" 2>&1 | tee push.log; st=${PIPESTATUS[0]}
check "push --dry-run lists only the layer, never the base" '[ $st = 0 ] && grep -q "disk uvmdata:" push.log && grep -q "not pushed" push.log'

uvm rmi "$img"
rm -rf "$store/cache/recovery-steps"
echo "kept: the base in $base ($(du -sh "$base" 2>/dev/null | cut -f1)); logs in $logs"
if [ $fail = 0 ]; then
  rm -rf "$store/cache/build-logs"
  echo "all checks passed"
else
  echo "some checks failed: the logs in $logs and $store/cache/build-logs (if there) show why"
fi
exit $fail
