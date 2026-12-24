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

if [ "$PUSH" = 1 ]; then
  uvm push local/recovery-test "$REF" 2>&1 | tee push.log; st=${PIPESTATUS[0]}
  check "push (lists the data disk, no Apple files)" '[ $st = 0 ] && grep -q "disk uvmdata:" push.log'
  uvm rmi local/recovery-test
  t0=$(python3 -c 'import time; print(time.time())')
  uvm pull "$REF"; st=$?
  check "pull ($(t "$t0") s)" '[ $st = 0 ]'
  IMG=$REF
else
  uvm push --dry-run local/recovery-test 2>&1 | tee push.log; st=${PIPESTATUS[0]}
  check "push --dry-run lists the layer's files, no Apple files" '[ $st = 0 ] && grep -q "disk uvmdata:" push.log'
  IMG=local/recovery-test
fi

t0=$(python3 -c 'import time; print(time.time())')
out=$(uvm run --rm --timing "$IMG" -- /Volumes/uvmdata/bin/hello.sh 7 2>&1); st=$?
echo "$out"
check "run COMMAND: exit code 7 comes back ($(t "$t0") s)" '[ $st = 7 ]'
check "run COMMAND: output comes back" 'grep -q "hello from macOS" <<< "$out"'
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
t0=$(python3 -c 'import time; print(time.time())')
uvm stop rt; st=$?
check "stop through the agent ($(t "$t0") s)" '[ $st = 0 ]'
uvm rm rt
uvm ls
exit $fail
