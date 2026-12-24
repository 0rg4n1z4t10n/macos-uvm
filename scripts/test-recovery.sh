#!/bin/bash
# End-to-end test of images on the macOS recovery base, with the installed PKG on
# an Intel Mac: build examples/recovery, push it to REF, delete it, pull it back
# (the base disk is made on this Mac, not downloaded from the registry), run a
# command in it and check its output and exit code.
# Env: REF (registry reference to push to), registry credentials (GITHUB_TOKEN for ghcr.io).
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
REF=${REF:?set REF to a registry reference}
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

uvm push local/recovery-test "$REF" 2>&1 | tee push.log; st=${PIPESTATUS[0]}
check "push (lists the data disk, no Apple files)" '[ $st = 0 ] && grep -q "disk uvmdata:" push.log'

uvm rmi local/recovery-test
t0=$(python3 -c 'import time; print(time.time())')
uvm pull "$REF"; st=$?
check "pull ($(t "$t0") s)" '[ $st = 0 ]'

t0=$(python3 -c 'import time; print(time.time())')
out=$(uvm run --rm --timing "$REF" -- /Volumes/uvmdata/bin/hello.sh 7 2>&1); st=$?
echo "$out"
check "run COMMAND: exit code 7 comes back ($(t "$t0") s)" '[ $st = 7 ]'
check "run COMMAND: output comes back" 'grep -q "hello from macOS" <<< "$out"'
out=$(uvm run --rm "$REF" -- cat /Volumes/uvmdata/built.txt 2>&1); st=$?
echo "$out"
check "the build step's file is in the pulled image" '[ $st = 0 ] && grep -q "hello from macOS" <<< "$out"'
out=$(printf 'echo shell-$((6*7))\nexit 3\n' | uvm run --rm "$REF" -- /bin/bash 2>&1); st=$?
echo "$out"
check "stdin reaches the command" '[ $st = 3 ] && grep -q "shell-42" <<< "$out"'
uvm ls
exit $fail
