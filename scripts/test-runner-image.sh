#!/bin/bash
# The runner image (examples/runner-recovery) with the installed PKG on an Intel Mac: build it, list what a push uploads,
# with PUSH=1 push it to REF and pull it back into an empty store, then what uvm-runner relies on: the job's one-time
# config at /Volumes/uvm-runner, read-only; (with NET=1) --boot-arg in the kernel's arguments; each VM writing to its own copy of the
# layer; uvm-run.sh doing nothing without a config; no copy of the config left on the Mac.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
PUSH=${PUSH:-0}
[ "$PUSH" = 1 ] && REF=${REF:?set REF to a registry reference}
img=local/runner-recovery
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
secs() { python3 -c 'import time; print(round(time.time() - '"$1"', 1))'; }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

uvm --version
# layer.sh downloads GitHub's runner in the build's VM, and a runner VM reaches GitHub: both need a network card,
# which needs root for now (sudo without a password, as on GitHub's Macs).
sudo -n true 2> /dev/null || { echo "FAIL: a network card (NET=1) needs sudo without a password"; exit 1; }
export NET=1
s=$(python3 -c 'import time; print(time.time())')
uvm build -t "$img" "$here/examples/runner-recovery" > "$work/build.log" 2>&1; st=$?
tail -15 "$work/build.log"
check "the runner image builds ($(secs "$s") s)" '[ $st = 0 ]'
[ $st = 0 ] || exit 1
uvm push --dry-run "$img" > "$work/dry.txt" 2>&1; st=$?
grep -E "^(base|services|layer files|disk )" "$work/dry.txt"
check "push --dry-run accepts it" '[ $st = 0 ]'
grep "^  /" "$work/dry.txt" | grep -vE "^  /(actions-runner|tools|licenses)/|^  /(jobs|jobs\.d/[^ ]+|uvm-layer\.json|[a-z-]+\.sh) \(" | sed 's/^/INFO: also in the layer:/' | head -20
check "nothing in the layer looks like Apple's" '! grep -E "^  /(System|usr|Library)/|dyld_shared_cache|\.framework/" "$work/dry.txt" | grep -q .'
check "the layer has the runner's, .NET's and Node's licences" \
  'for f in actions-runner dotnet-runtime dotnet-runtime-third-party-notices node; do grep -q "^  /licenses/$f.txt " "$work/dry.txt" || exit 1; done'

if [ "$PUSH" = 1 ]; then
  s=$(python3 -c 'import time; print(time.time())')
  uvm push "$img" "$REF" > "$work/push.log" 2>&1; st=$?; tail -3 "$work/push.log"
  check "push to the registry ($(secs "$s") s)" '[ $st = 0 ]'
  export UVM_HOME="$work/store"
  s=$(python3 -c 'import time; print(time.time())')
  uvm pull "$REF" > "$work/pull.log" 2>&1; st=$?; tail -3 "$work/pull.log"
  check "pull into an empty store, base and services made here ($(secs "$s") s)" '[ $st = 0 ]'
  img=$REF
fi

job=$work/job; mkdir -m 700 "$job"; echo "uvm-test-config-$$" > "$job/jitconfig"; chmod 600 "$job/jitconfig"
s=$(python3 -c 'import time; print(time.time())')
uvm run --rm -v "$job:uvm-runner:ro" --boot-arg uvm_test_arg=1 "$img" -- /bin/sh -c \
  'cat /Volumes/uvm-runner/jitconfig; sysctl -n kern.bootargs; touch /Volumes/uvm-runner/x 2> /dev/null && echo share-writable || echo share-read-only
   echo one > /Volumes/actions-runner/written-by-the-first-vm && echo layer-writable' > "$work/one.txt" 2>&1; st=$?
cat "$work/one.txt"
check "a VM runs with the job's folder and a boot argument ($(secs "$s") s)" '[ $st = 0 ]'
check "the job's config is at /Volumes/uvm-runner" 'grep -q "^uvm-test-config-$$$" "$work/one.txt"'
check "the VM can't write there" 'grep -q "^share-read-only$" "$work/one.txt"'
check "--boot-arg is in the kernel's arguments" 'grep -q "uvm_test_arg=1" "$work/one.txt"'
check "the VM writes to its layer" 'grep -q "^layer-writable$" "$work/one.txt"'
check "no copy of the config is left on the Mac" '! ls /tmp/uvm-$(id -u)/*/share-* > /dev/null 2>&1'
uvm run --rm "$img" -- /bin/sh -c 'cat /Volumes/actions-runner/written-by-the-first-vm 2> /dev/null || echo own-copy' > "$work/two.txt" 2>&1
cat "$work/two.txt"
check "the next VM has its own copy of the layer" 'grep -q "^own-copy$" "$work/two.txt"'
mkdir -m 700 "$work/empty"
uvm run --rm -v "$work/empty:uvm-runner:ro" "$img" -- /Volumes/actions-runner/uvm-run.sh > "$work/none.txt" 2>&1; st=$?
cat "$work/none.txt"
check "uvm-run.sh without a config does nothing" '[ $st = 0 ] && grep -q "no runner config" "$work/none.txt"'
exit $fail
