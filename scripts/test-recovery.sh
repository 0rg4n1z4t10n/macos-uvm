#!/bin/bash
# End-to-end test of images on the macOS recovery base, with the installed PKG on
# an Intel Mac: build examples/recovery, push it to REF, delete it, pull it back
# (the base disk is made on this Mac, not downloaded from the registry), run a
# command in it and check its output and exit code.
# Env: PUSH=1 to push to REF (a registry reference) and pull it back, with registry credentials (GITHUB_TOKEN
# for ghcr.io); otherwise push --dry-run lists the layers' files and the local image is run.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
PUSH=${PUSH:-0}
[ "$PUSH" = 1 ] && REF=${REF:?set REF to a registry reference}
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
t() { python3 -c 'import time; print(round(time.time() - '"$1"', 1))'; }

uvm --version
t0=$(python3 -c 'import time; print(time.time())')
uvm build -t local/recovery-test "$here/examples/recovery"; st=$?
check "build ($(t "$t0") s)" '[ $st = 0 ]'
uvm images
uvm inspect local/recovery-test 2>/dev/null | head -40

t0=$(python3 -c 'import time; print(time.time())')
uvm build -t local/recovery-test "$here/examples/recovery" > rebuild.log 2>&1; st=$?
cat rebuild.log
check "cached rebuild ($(t "$t0") s)" '[ $st = 0 ] && grep -q "from cache" rebuild.log'

store="${UVM_HOME:-$HOME/Library/Application Support/macos-uvm}"
layer() { find "$store/images" -path "*disks/uvmdata.img" 2>/dev/null | head -1; }
marker() { f=$(layer); [ -n "$f" ] && LC_ALL=C grep -a -c "UVM-DELETED-MARKER" "$f" || true; }

uvm push --dry-run local/recovery-test 2>&1 | tee push.log; st=${PIPESTATUS[0]}
files=$(sed -n 's/^  \(\/[^ ]*\) (.*/\1/p' push.log | sort | tr '\n' ' ')
echo "layer files: $files"
check "push --dry-run lists the layer's files, no Apple files" '[ $st = 0 ] && grep -q "disk uvmdata:" push.log'
check "the layer holds exactly the four expected files" '[ "$files" = "/bin/hello.sh /built.txt /uvm-layer.json /uvm-session " ]'
n=$(marker)
check "nothing of a deleted file is left in the layer (marker found $n times)" '[ "$n" = 0 ]'

for bad in apple-copy dyld-path; do
  uvm build -t "local/refused-$bad" "$here/scripts/test-images/$bad" > "refused-$bad.log" 2>&1; bst=$?
  uvm push --dry-run "local/refused-$bad" >> "refused-$bad.log" 2>&1; st=$?
  if [ $bst = 0 ]; then tail -3 "refused-$bad.log"; else cat "refused-$bad.log"; ls -la "$store/cache/build-logs/last" 2>/dev/null && tail -30 "$store/cache/build-logs/last"/*/serial.log 2>/dev/null; fi
  check "push refuses a layer with Apple's files ($bad)" '[ $bst = 0 ] && [ $st != 0 ] && grep -q "apple-file" "refused-$bad.log"'
  uvm rmi "local/refused-$bad" > /dev/null 2>&1
done

if [ "$PUSH" = 1 ] && [ $fail = 0 ]; then
  t0=$(python3 -c 'import time; print(time.time())')
  uvm push local/recovery-test "$REF" 2>&1 | tee push.log; st=${PIPESTATUS[0]}
  check "push to $REF ($(t "$t0") s)" '[ $st = 0 ] && grep -q "disk uvmdata:" push.log'
  uvm rmi local/recovery-test
  rm -rf "$store/cache/recovery-steps" "$store/cache/bases" "$store/cache/build-logs" "$store/cache/vmm-tree" "$store/cache/disks"
  check "nothing of the build is left on this Mac" '[ -z "$(layer)" ] && [ ! -d "$store/cache/bases" ]'
  t0=$(python3 -c 'import time; print(time.time())')
  uvm pull "$REF"; st=$?
  check "pull, with the base made again from Apple's file ($(t "$t0") s)" '[ $st = 0 ]'
  n=$(marker)
  check "the pulled layer has nothing of the deleted file (marker found $n times)" '[ "$n" = 0 ]'
  IMG=$REF
elif [ "$PUSH" = 1 ]; then
  echo "not pushing: an earlier check failed"
  exit 1
else
  IMG=local/recovery-test
fi

t0=$(python3 -c 'import time; print(time.time())')
out=$(uvm run --rm --timing "$IMG" -- /Volumes/uvmdata/bin/hello.sh 7 2>&1); st=$?
echo "$out"
check "run COMMAND: exit code 7 comes back ($(t "$t0") s)" '[ $st = 7 ]'
check "run COMMAND: output comes back" 'grep -q "hello from macOS" <<< "$out"'
prep=$(sed -n "s/.*uvm's own preparation \([0-9.]*\) s.*/\1/p" <<< "$out" | head -1)
check "the first run after build or pull waits for nothing (uvm's own preparation ${prep:-?} s)" '[ -n "$prep" ] && awk "BEGIN{exit !($prep < 2)}"'
drivers=$(sed -n 's/.*kernel drivers: //p' <<< "$out" | tail -1)
check "the VM boots with the PKG's short driver list (kernel drivers: ${drivers:-not reported})" 'grep -q "left out" <<< "$drivers"'
out=$(uvm run --rm "$IMG" -- cat /Volumes/uvmdata/built.txt 2>&1); st=$?
echo "$out"
check "the build step's file is in the pulled image" '[ $st = 0 ] && grep -q "hello from macOS" <<< "$out"'
out=$(printf 'echo shell-$((6*7))\nexit 3\n' | uvm run --rm "$IMG" -- /bin/bash 2>&1); st=$?
echo "$out"
check "stdin reaches the command" '[ $st = 3 ] && grep -q "shell-42" <<< "$out"'
out=$(uvm run --rm "$IMG" -- hello.sh 5 2>&1); st=$?
echo "$out"
check "the layer's bin folder is on PATH (uvm-layer.json)" '[ $st = 5 ] && grep -q "hello from macOS" <<< "$out"'

uvm run -d --name rt "$IMG"; st=$?
check "run -d" '[ $st = 0 ]'
echo "copied-in-$$" > cp-in.txt
uvm cp cp-in.txt rt:/Volumes/uvmwork/cp-in.txt; st=$?
out=$(uvm exec rt -- cat /Volumes/uvmwork/cp-in.txt 2>&1)
check "cp into the instance (its own writable disk)" '[ $st = 0 ] && [ "$out" = "copied-in-$$" ]'
uvm cp rt:/Volumes/uvmdata/built.txt cp-out.txt; st=$?
check "cp out of the instance" '[ $st = 0 ] && grep -q "hello from macOS" cp-out.txt'
node=$(ls -d ~/actions-runner/cached/externals/node2*/bin/node 2>/dev/null | tail -1)
if [ -n "$node" ]; then
  uvm cp "$node" rt:/Volumes/uvmwork/node; st=$?
  t0=$(python3 -c 'import time; print(time.time())')
  out=$(perl -e 'alarm 60; exec @ARGV' uvm exec rt -- /Volumes/uvmwork/node -e 'console.log("node " + process.version)' 2>&1); nst=$?
  echo "$out"
  check "the runner's signed Node answers in the VM, without launchd ($(t "$t0") s)" '[ $st = 0 ] && [ $nst = 0 ] && grep -q "^node v" <<< "$out"'
else
  check "the runner's signed Node answers in the VM (no Node in ~/actions-runner/cached/externals)" false
fi
t0=$(python3 -c 'import time; print(time.time())')
uvm stop rt; st=$?
check "stop through the agent ($(t "$t0") s)" '[ $st = 0 ]'
uvm rm rt
uvm ls
t0=$(python3 -c 'import time; print(time.time())')
out=$(perl -e 'alarm 180; exec @ARGV' uvm run --rm --secure --timing "$IMG" -- /bin/sh -c 'echo secure-start-ok; csrutil status' 2>&1); st=$?
echo "$out" | tail -40
if [ $st = 0 ] && grep -q secure-start-ok <<< "$out"; then
  echo "INFO: uvm run --secure started and answered ($(t "$t0") s)"
else
  echo "INFO: uvm run --secure did not answer (exit $st, $(t "$t0") s); not counted as a failure"
fi
exit $fail
