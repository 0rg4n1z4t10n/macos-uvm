#!/bin/bash
# End-to-end test of images on the macOS recovery base, with the installed PKG on
# an Intel Mac: build examples/recovery, push it to REF, delete it, pull it back
# (the base disk is made on this Mac, not downloaded from the registry), run a
# command in it and check its output and exit code.
# QUICK=1 is the short check for every release: one build, runs, an exec and a stop, no rebuild, push, pull or cp.
# Env: PUSH=1 to push to REF (a registry reference) and pull it back, with registry credentials (GITHUB_TOKEN
# for ghcr.io); otherwise push --dry-run lists the layers' files and the local image is run.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
PUSH=${PUSH:-0}
QUICK=${QUICK:-0}
[ "$QUICK" = 1 ] && PUSH=0
full() { [ "$QUICK" != 1 ]; }
[ "$PUSH" = 1 ] && REF=${REF:?set REF to a registry reference}
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
t() { python3 -c 'import time; print(round(time.time() - '"$1"', 1))'; }

uvm --version
store="${UVM_HOME:-$HOME/Library/Application Support/macos-uvm}"
# A small one-step layer that can't be read after its build: what the disk looks like, and which change makes it build.
diagnose() {
  local img="$store/cache/build-logs/last-layer/uvmdata.img" d v
  if [ -f "$img" ]; then
    echo "DIAG: kept layer $(stat -f %z "$img") bytes, $(du -k "$img" | cut -f1) KB allocated"
    echo "DIAG: GPT header at 512: $(dd if="$img" bs=512 skip=1 count=1 2>/dev/null | head -c 8 | od -An -c | tr -s ' ')"
    echo "DIAG: nonzero bytes in the first 1 MiB: $(dd if="$img" bs=1m count=1 2>/dev/null | tr -d '\0' | wc -c | tr -d ' ')"
    echo "DIAG: HFS+ signature at 20480+1024: $(dd if="$img" bs=1 skip=21504 count=2 2>/dev/null | od -An -c | tr -s ' ')"
    hdiutil imageinfo -format "$img" 2>&1 | sed 's/^/DIAG: /' | head -3
    cp -c "$img" diag-rw.img && m=$(mktemp -d) &&
      if hdiutil attach -nobrowse -noverify -imagekey diskimage-class=CRawDiskImage -mountpoint "$m" diag-rw.img > diag-attach.txt 2>&1; then
        echo "DIAG: attached read-write (journal replayed): $(find "$m" -type f | sed "s|$m||" | sort | tr '\n' ' ')"
        hdiutil detach -force "$m" > /dev/null 2>&1
      else
        echo "DIAG: read-write attach fails too: $(tail -1 diag-attach.txt)"
      fi
    rm -f diag-rw.img
  fi
  for v in "TRIM=0" "UVM_VMM_CLOCK_LATER= UVM_VMM_KEEP_KLD= UVM_VMM_FRESH_PANIC= UVM_VMM_WHOLE_NEST=" "MORE=1" "DISK=1GiB"; do
    d=$(mktemp -d); cp "$here/scripts/test-images/$1/uvm.yaml" "$d/"
    case $v in
      MORE=1) printf '  - run: sync\n' >> "$d/uvm.yaml" ;;
      DISK=1GiB) sed -i '' 's/^disk: .*/disk: 1GiB/' "$d/uvm.yaml" ;;
    esac
    case $v in MORE=1|DISK=1GiB) e="" ;; *) e=$v ;; esac
    env $e uvm build --no-cache -t "local/diag-$1" "$d" > diag.log 2>&1 && r=builds || r="fails: $(grep -m1 error diag.log | cut -c1-120)"
    echo "INFO: $1 with $v $r"
    uvm rmi "local/diag-$1" > /dev/null 2>&1; rm -rf "$d"
  done
}

# First, so that a failure shows early. The first build also makes the base.
for bad in apple-copy dyld-path; do
  uvm build -t "local/refused-$bad" "$here/scripts/test-images/$bad" > "refused-$bad.log" 2>&1; bst=$?
  uvm push --dry-run "local/refused-$bad" >> "refused-$bad.log" 2>&1; st=$?
  if [ $bst = 0 ]; then tail -3 "refused-$bad.log"; else cat "refused-$bad.log"; [ "$bad" = apple-copy ] && diagnose "$bad"; fi
  check "push refuses a layer with Apple's files ($bad)" '[ $bst = 0 ] && [ $st != 0 ] && grep -q "apple-file" "refused-$bad.log"'
  uvm rmi "local/refused-$bad" > /dev/null 2>&1
done
t0=$(python3 -c 'import time; print(time.time())')
uvm build -t local/recovery-test "$here/examples/recovery"; st=$?
check "build ($(t "$t0") s)" '[ $st = 0 ]'
uvm images
uvm inspect local/recovery-test 2>/dev/null | head -40

if full; then
t0=$(python3 -c 'import time; print(time.time())')
uvm build -t local/recovery-test "$here/examples/recovery" > rebuild.log 2>&1; st=$?
cat rebuild.log
check "cached rebuild ($(t "$t0") s)" '[ $st = 0 ] && grep -q "from cache" rebuild.log'
fi

layer() { find "$store/images" -path "*disks/uvmdata.img" 2>/dev/null | head -1; }
marker() { f=$(layer); [ -n "$f" ] && LC_ALL=C grep -a -c "UVM-DELETED-MARKER" "$f" || true; }

if full; then
uvm push --dry-run local/recovery-test 2>&1 | tee push.log; st=${PIPESTATUS[0]}
files=$(sed -n 's/^  \(\/[^ ]*\) (.*/\1/p' push.log | sort | tr '\n' ' ')
echo "layer files: $files"
check "push --dry-run lists the layer's files, no Apple files" '[ $st = 0 ] && grep -q "disk uvmdata:" push.log'
check "the layer holds exactly the four expected files" '[ "$files" = "/bin/hello.sh /built.txt /uvm-layer.json /uvm-session " ]'
n=$(marker)
check "nothing of a deleted file is left in the layer (marker found $n times)" '[ "$n" = 0 ]'

fi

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
if full; then
out=$(uvm run --rm "$IMG" -- cat /Volumes/uvmdata/built.txt 2>&1); st=$?
echo "$out"
check "the build step's file is in the pulled image" '[ $st = 0 ] && grep -q "hello from macOS" <<< "$out"'
out=$(printf 'echo shell-$((6*7))\nexit 3\n' | uvm run --rm "$IMG" -- /bin/bash 2>&1); st=$?
echo "$out"
check "stdin reaches the command" '[ $st = 3 ] && grep -q "shell-42" <<< "$out"'
out=$(uvm run --rm "$IMG" -- hello.sh 5 2>&1); st=$?
echo "$out"
check "the layer's bin folder is on PATH (uvm-layer.json)" '[ $st = 5 ] && grep -q "hello from macOS" <<< "$out"'
fi

uvm run -d --name rt "$IMG"; st=$?
check "run -d" '[ $st = 0 ]'
out=$(uvm exec rt -- /bin/echo exec-ok 2>&1); st=$?
check "exec in the running instance" '[ $st = 0 ] && [ "$out" = exec-ok ]'
node=$(ls -d ~/actions-runner/cached/externals/node2*/bin/node 2>/dev/null | tail -1)
nodejs='console.log("node " + process.version)'
if [ -n "$node" ]; then
  uvm cp "$node" rt:/Volumes/uvmwork/node; st=$?
  t0=$(python3 -c 'import time; print(time.time())')
  out=$(perl -e 'alarm 60; exec @ARGV' uvm exec rt -- /Volumes/uvmwork/node -e "$nodejs" 2>&1); nst=$?
  echo "$out"
  check "the runner's signed Node answers in the VM, without launchd ($(t "$t0") s)" '[ $st = 0 ] && [ $nst = 0 ] && grep -q "^node v" <<< "$out"'
else
  check "the runner's signed Node answers in the VM (no Node in ~/actions-runner/cached/externals)" false
fi
if full; then
echo "copied-in-$$" > cp-in.txt
uvm cp cp-in.txt rt:/Volumes/uvmwork/cp-in.txt; st=$?
out=$(uvm exec rt -- cat /Volumes/uvmwork/cp-in.txt 2>&1)
check "cp into the instance (its own writable disk)" '[ $st = 0 ] && [ "$out" = "copied-in-$$" ]'
uvm cp rt:/Volumes/uvmdata/built.txt cp-out.txt; st=$?
check "cp out of the instance" '[ $st = 0 ] && grep -q "hello from macOS" cp-out.txt'
fi
t0=$(python3 -c 'import time; print(time.time())')
uvm stop rt; st=$?
check "stop through the agent ($(t "$t0") s)" '[ $st = 0 ]'
uvm rm rt
if [ -n "$node" ]; then
  uvm run -d --code-signing-checks --name cs "$IMG"; st=$?
  uvm cp "$node" cs:/Volumes/uvmwork/node
  out=$(perl -e 'alarm 60; exec @ARGV' uvm exec cs -- /Volumes/uvmwork/node -e "$nodejs" 2>&1); nst=$?
  echo "$out (exit $nst)"
  ls=$(uvm exec cs -- /bin/echo apple-ok 2>&1)
  check "--code-signing-checks: Apple's programs run, the developer-signed Node is refused without Apple's services (exit $nst)" '[ $st = 0 ] && [ "$ls" = apple-ok ] && [ $nst != 0 ] && ! grep -q "^node v" <<< "$out"'
  uvm stop cs; uvm rm cs
fi
uvm ls
exit $fail
