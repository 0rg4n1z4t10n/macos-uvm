#!/bin/bash
# End-to-end test of images on the macOS recovery base, with the installed PKG on
# an Intel Mac: build examples/recovery, push it to REF, delete it, pull it back
# (the base disk is made on this Mac, not downloaded from the registry), run a
# command in it and check its output and exit code.
# QUICK=1 is the short check for every release: one build, runs, an exec, cp, ports, shared folders, start/restart and a stop; no rebuild,
# push or pull.
# PART=1, 2 or 3 runs a third, each on a Mac of its own (GitHub's Macs stop answering after about a dozen VM starts): 1 the build,
# push, pull, runs and from: host; 2 shared folders and what a VM keeps; 3 ports and --code-signing-checks.
# PART=writes builds and then only looks at what a VM keeps over stop, start and kill, from both sides (4 starts).
# Env: PUSH=1 to push to REF (a registry reference) and pull it back, with registry credentials (GITHUB_TOKEN
# for ghcr.io); otherwise push --dry-run lists the layers' files and the local image is run.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
PUSH=${PUSH:-0}
QUICK=${QUICK:-0}
[ "$QUICK" = 1 ] && PUSH=0
full() { [ "$QUICK" != 1 ]; }
part() { [ -z "${PART:-}" ] || [ "$PART" = "$1" ]; }
[ "$PUSH" = 1 ] && REF=${REF:?set REF to a registry reference}
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
t() { python3 -c 'import time; print(round(time.time() - '"$1"', 1))'; }
stamp() { while IFS= read -r l; do printf '%s %s\n' "$(date -u +%H:%M:%S)" "$l"; done; }

uvm --version
store="${UVM_HOME:-$HOME/Library/Application Support/macos-uvm}"
node=$(ls -d ~/actions-runner/cached/externals/node2*/bin/node 2>/dev/null | tail -1)
nodejs='console.log("node " + process.version)'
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
if part 1; then
for bad in apple-copy dyld-path; do
  echo "$(date -u +%H:%M:%S) step: uvm build of $bad"
  uvm build -t "local/refused-$bad" "$here/scripts/test-images/$bad" 2>&1 | stamp | tee "refused-$bad.log"; bst=${PIPESTATUS[0]}
  uvm push --dry-run "local/refused-$bad" >> "refused-$bad.log" 2>&1; st=$?
  tail -2 "refused-$bad.log"
  [ $bst = 0 ] || [ "$bad" != apple-copy ] || diagnose "$bad"
  check "push refuses a layer with Apple's files ($bad)" '[ $bst = 0 ] && [ $st != 0 ] && grep -q "apple-file" "refused-$bad.log"'
  uvm rmi "local/refused-$bad" > /dev/null 2>&1
done
fi
t0=$(python3 -c 'import time; print(time.time())')
echo "$(date -u +%H:%M:%S) step: uvm build of examples/recovery"
uvm build -t local/recovery-test "$here/examples/recovery" 2>&1 | stamp; st=${PIPESTATUS[0]}
check "build ($(t "$t0") s)" '[ $st = 0 ]'
uvm images
uvm inspect local/recovery-test 2>/dev/null | head -40

if full && part 1; then
t0=$(python3 -c 'import time; print(time.time())')
echo "$(date -u +%H:%M:%S) step: cached rebuild"
uvm build -t local/recovery-test "$here/examples/recovery" 2>&1 | stamp > rebuild.log; st=${PIPESTATUS[0]}
cat rebuild.log
check "cached rebuild ($(t "$t0") s)" '[ $st = 0 ] && grep -q "from cache" rebuild.log'
fi

layer() { find "$store/images" -path "*disks/uvmdata.img" 2>/dev/null | head -1; }
marker() { f=$(layer); [ -n "$f" ] && LC_ALL=C grep -a -c "UVM-DELETED-MARKER" "$f" || true; }

if full && part 1; then
uvm push --dry-run local/recovery-test 2>&1 | tee push.log; st=${PIPESTATUS[0]}
files=$(sed -n 's/^  \(\/[^ ]*\) (.*/\1/p' push.log | sort | tr '\n' ' ')
echo "layer files: $files"
check "push --dry-run lists the layer's files, no Apple files" '[ $st = 0 ] && grep -q "disk uvmdata:" push.log'
check "the layer holds exactly the four expected files" '[ "$files" = "/bin/hello.sh /built.txt /uvm-layer.json /uvm-session " ]'
n=$(marker)
check "nothing of a deleted file is left in the layer (marker found $n times)" '[ "$n" = 0 ]'

fi

if [ "$PUSH" = 1 ] && [ $fail = 0 ] && part 1; then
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
elif [ "$PUSH" = 1 ] && part 1; then
  echo "not pushing: an earlier check failed"
  exit 1
else
  IMG=local/recovery-test
fi

if part 2; then
# Shared folders: live both ways, :ro refused in the guest by the VMM, and a base made before its agent had refresh made again.
sh=$(mktemp -d); echo from-host > "$sh/file"; g=/Users/Shared/uvm-share
uvm run -d --name vt -v "$sh:$g" -v "$sh:/tmp/uvm-ro:ro" "$IMG"; st=$?
out=$(uvm exec vt -- cat "$g/file" 2>&1)
check "-v shows the host's files in the guest" '[ $st = 0 ] && [ "$out" = from-host ]'
echo changed-on-host > "$sh/file"; echo new-on-host > "$sh/new"
out=$(uvm exec vt -- /bin/sh -c "cat $g/file $g/new" 2>&1)
check "a write on the host is seen in the guest's next command" '[ "$(echo $out)" = "changed-on-host new-on-host" ]'
out=$(uvm exec vt -- /bin/sh -c "echo from-guest > /tmp/uvm-ro/guest.txt" 2>&1); st=$?
echo "$out"
check ":ro refuses a write in the guest (exit $st)" '[ $st != 0 ] && [ ! -e "$sh/guest.txt" ] && [ "$(uvm exec vt -- cat /tmp/uvm-ro/file 2>&1)" = changed-on-host ]'
uvm exec vt -- /bin/sh -c "echo from-guest > $g/guest.txt && mkdir $g/d && echo deep > $g/d/f"; st=$?
check "a write in the guest is seen on the host" '[ $st = 0 ] && [ "$(cat "$sh/guest.txt" "$sh/d/f" 2>&1 | tr "\n" " ")" = "from-guest deep " ]'
uvm stop vt; uvm rm vt
out=$(uvm run --rm -v "$sh:/src" "$IMG" -- /bin/sh -c "cat /src/file && echo from-guest-src > /src/written.txt" 2>&1); st=$?
echo "$out"
check "-v HOSTDIR:/src works on the read-only / and a file the guest writes there is on the Mac (exit $st)" '[ $st = 0 ] && grep -q changed-on-host <<< "$out" && [ "$(cat "$sh/written.txt" 2>&1)" = from-guest-src ]'
out=$(uvm run --rm --timing -v "$sh:/uvm-two/rw" -v "$sh:/uvm-two/ro:ro" "$IMG" -- /bin/sh -c "cat /uvm-two/rw/file /uvm-two/ro/file" 2>&1); st=$?
echo "$out"
mount_s=$(sed -n 's/^timing: .*, mount \([0-9.]*\)s.*/\1/p' <<< "$out" | head -1)
echo "INFO: two -v folders at new paths made and mounted by one uvm-init share in ${mount_s:-?} s"
check "two -v folders at new paths are mounted by one uvm-init share (exit $st, mount ${mount_s:-?} s)" '[ $st = 0 ] && [ "$(grep -c changed-on-host <<< "$out")" = 2 ] && [ -n "$mount_s" ]'
store_img=$(uvm inspect "$IMG" | python3 -c 'import json, sys; print(json.load(sys.stdin)["path"])')
if [ -f "$store_img/boot/agent-features" ]; then
  rm "$store_img/boot/agent-features"
  t0=$(python3 -c 'import time; print(time.time())')
  out=$(uvm run --rm -v "$sh:$g" "$IMG" -- cat "$g/file" 2>&1); st=$?
  echo "$out"
  check "an image whose base predates shared folders gets it made again, said once ($(t "$t0") s)" '[ $st = 0 ] && [ "$(grep -c "predates shared folders" <<< "$out")" = 1 ] && grep -q changed-on-host <<< "$out" && [ -f "$store_img/boot/agent-features" ]'
else
  check "the image's base records its agent's features ($store_img/boot/agent-features)" false
fi
if full; then
vol=$(mktemp -d); cp "$here/examples/recovery/"* "$vol/"; printf 'volumes: ["%s:/Users/Shared/from-yaml:ro"]\n' "$sh" >> "$vol/uvm.yaml"
out=$(uvm build -t local/volumes-yaml "$vol" 2>&1); st=$?
echo "$out" | tail -2
out=$(uvm run --rm local/volumes-yaml -- cat /Users/Shared/from-yaml/file 2>&1); rst=$?
echo "$out"
check "volumes: in uvm.yaml on from: recovery is shared by uvm run (build $st, run $rst)" '[ $st = 0 ] && [ $rst = 0 ] && grep -q changed-on-host <<< "$out"'
uvm rmi local/volumes-yaml > /dev/null 2>&1
rm -rf "$vol"
fi
rm -rf "$sh"
fi

if part 1; then
t0=$(python3 -c 'import time; print(time.time())')
out=$(uvm run --rm --timing "$IMG" -- /Volumes/uvmdata/bin/hello.sh 7 2>&1); st=$?
echo "$out"
check "run COMMAND: exit code 7 comes back ($(t "$t0") s)" '[ $st = 7 ]'
check "run COMMAND: output comes back" 'grep -q "hello from macOS" <<< "$out"'
prep=$(sed -n "s/.*uvm's own preparation \([0-9.]*\) s.*/\1/p" <<< "$out" | head -1)
check "the first run after build or pull waits for nothing (uvm's own preparation ${prep:-?} s)" '[ -n "$prep" ] && awk "BEGIN{exit !($prep < 2)}"'
drivers=$(sed -n 's/.*kernel drivers: //p' <<< "$out" | tail -1)
check "the VM boots with the PKG's short driver list (kernel drivers: ${drivers:-not reported})" 'grep -q "left out" <<< "$drivers"'
out=$(uvm run --rm "$IMG" -- /bin/sh -c 'printf abc | /usr/local/uvm/uvm-init sha256 -' 2>&1); st=$?
check "uvm-init sha256 in the VM, for build steps (Recovery has no openssl)" '[ $st = 0 ] && grep -q "^ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  -$" <<< "$out"'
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
fi

if part 2; then
uvm run -d --name rt "$IMG"; st=$?
check "run -d" '[ $st = 0 ]'
out=$(uvm exec rt -- /bin/echo exec-ok 2>&1); st=$?
check "exec in the running instance" '[ $st = 0 ] && [ "$out" = exec-ok ]'
uvm exec rt -- /bin/sh -c "/usr/local/uvm/uvm-init writable /opt && echo kept-$$ > /opt/uvm-kept.txt && echo work-$$ > /Volumes/uvmwork/uvm-kept.txt && sync"; kst=$?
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
rm -rf cpdir cp-a cp-b; mkdir -p cpdir/sub; echo top > cpdir/a.txt; echo deep > cpdir/sub/b.txt
w=/Volumes/uvmwork
uvm cp cpdir rt:$w/tree > /dev/null; st=$?
uvm cp cpdir rt:$w/tree > /dev/null; st2=$?
out=$(uvm exec rt -- /bin/sh -c "cat $w/tree/sub/b.txt $w/tree/cpdir/a.txt" 2>&1)
check "cp of a folder in: a new path becomes the folder, an existing folder gets it inside" '[ $st = 0 ] && [ $st2 = 0 ] && [ "$(echo $out)" = "deep top" ]'
uvm exec rt -- /bin/mkdir $w/flat; uvm cp cpdir/. rt:$w/flat > /dev/null; st=$?
out=$(uvm exec rt -- /bin/ls $w/flat 2>&1)
check "cp of SRC/. in copies only what is inside" '[ $st = 0 ] && [ "$(echo $out)" = "a.txt sub" ]'
uvm cp rt:$w/tree cp-a; st=$?; mkdir cp-b; uvm cp rt:$w/tree/. cp-b; st2=$?
check "cp of a folder out, and of SRC/. into an existing folder" '[ $st = 0 ] && [ $st2 = 0 ] && [ "$(cat cp-a/sub/b.txt cp-b/a.txt cp-b/cpdir/a.txt | tr "\n" " ")" = "deep top top " ] && [ ! -e cp-b/tree ]'
uvm cp rt:$w/tree - > cp-tree.tar; st=$?
tar tf cp-tree.tar | sort > cp-tree.txt; cat cp-tree.txt | tr '\n' ' '; echo
check "cp of a folder out to - writes a tar archive" '[ $st = 0 ] && grep -q "tree/sub/b.txt$" cp-tree.txt && grep -q "tree/cpdir/a.txt$" cp-tree.txt'
t0=$(python3 -c 'import time; print(time.time())')
uvm stop rt; st=$?
check "stop through the agent ($(t "$t0") s)" '[ $st = 0 ]'
uvm start rt; st=$?
out=$(uvm exec rt -- /bin/cat /opt/uvm-kept.txt /Volumes/uvmwork/uvm-kept.txt 2>&1)
check "files written outside -v folders (/opt, /Volumes/uvmwork) survive uvm stop and uvm start (write $kst, start $st)" '[ $kst = 0 ] && [ $st = 0 ] && [ "$(echo $out)" = "kept-$$ work-$$" ]'
uvm rm -f rt
uvm run -d --name rt "$IMG"; st=$?
out=$(uvm exec rt -- /bin/cat /opt/uvm-kept.txt /Volumes/uvmwork/uvm-kept.txt 2>&1); cst=$?
check "they are gone after uvm rm and a new uvm run (run $st, cat $cst)" '[ $st = 0 ] && [ $cst != 0 ] && ! grep -q "kept-$$\|work-$$" <<< "$out"'
uvm rm -f rt

kinst="$store/instances/kt"
uvm run -d --name kt "$IMG"; st=$?
uvm exec kt -- /bin/sh -c "/usr/local/uvm/uvm-init writable /opt && echo first > /opt/uvm-kill-first.txt && sync"; wst=$?
uvm exec -d kt -- /bin/sh -c 'i=0; while :; do i=$((i + 1)); echo "$i" > /opt/uvm-kill-$((i % 50)).txt; dd if=/dev/zero of=/Volumes/uvmwork/kill-$((i % 20)).bin bs=64k count=16 2> /dev/null; done' > /dev/null
sleep 3
uvm kill kt; kst=$?
out=$(uvm start kt 2>&1); sst=$?
echo "$out" | tail -3
check "a VM killed while writing to its system disk isn't started again with those writes (run $st, writable $wst, kill $kst, start $sst)" '[ $st = 0 ] && [ $wst = 0 ] && [ $kst = 0 ] && [ $sst != 0 ] && grep -q "writes-unclean: instance kt was turned off without syncing" <<< "$out" && grep -q "uvm rm kt" <<< "$out" && [ -e "$kinst/running" ]'
rm -f "$kinst/disk.writes"
uvm start kt; st=$?
out=$(uvm exec kt -- /bin/sh -c 'mount | grep uvmwork; touch /Volumes/uvmwork/after-kill && echo uvmwork-writable; ls /Volumes/uvmwork | wc -l' 2>&1)
uvm stop kt > /dev/null
echo "INFO: after the kill, the guest says about uvmwork: $(echo $out)"
echo "INFO: its serial line: $(grep -h 'disks:' "$kinst/logs/last-serial.log" 2> /dev/null | grep -i 'uvmwork\|unmounted' | tr '\n' ' ')"
check "after deleting disk.writes as the message says, uvm start works and /Volumes/uvmwork mounts (start $st)" '[ $st = 0 ] && grep -q "/Volumes/uvmwork" <<< "$out" && [ ! -e "$kinst/running" ]'
uvm rm -f kt
fi

if [ "${PART:-}" = writes ]; then
# What a VM writes, looked at from both sides: the guest's mounts, the files the VMM has open, and disk.writes' written pages.
pages() { python3 - "$1" <<'PY'
import os, struct, sys
p = sys.argv[1]
if not os.path.exists(p): print("no file"); sys.exit()
n = os.path.getsize(p)
if n < 32: print("size %d, no trailer" % n); sys.exit()
with open(p, "rb") as f:
    f.seek(n - 32); t = f.read(32)
    if t[:8] != b"UVMCOW1\0": print("size %d, no trailer" % n); sys.exit()
    size, bsize, bmtime = struct.unpack("<QQQ", t[8:])
    pg = (size + 4095) // 4096
    f.seek(pg * 4096); bm = f.read((pg + 7) // 8)
print("size %d, disk %d, base %d/%d, written pages %d" % (n, size, bsize, bmtime, sum(bin(b).count("1") for b in bm)))
PY
}
host() {
  local i="$store/instances/$1"
  echo "INFO: [$2] instance folder: $(ls -l "$i" 2>&1 | tail -n +2 | awk '{print $5, $6, $7, $8, $9}' | tr '\n' ';')"
  echo "INFO: [$2] disk.writes: $(pages "$i/disk.writes")"
  echo "INFO: [$2] uvmwork.img: $(stat -f '%z bytes, %b blocks, modified %Sm' "$i/uvmwork.img" 2>&1)"
  local v; v=$(pgrep -f uvm-vmm-core | head -1)
  [ -n "$v" ] && echo "INFO: [$2] VMM $v has open: $(lsof -p "$v" 2>/dev/null | awk '$NF ~ /\.img|writes|\.map/ {print $4, $NF}' | tr '\n' ';')"
  [ -n "$v" ] && echo "INFO: [$2] VMM's arguments: $(ps -o args= -p "$v" | tr ' ' '\n' | grep -E '^[0-9]+,' | tr '\n' ' ')"
}
guest() { uvm exec "$1" -- /bin/sh -c 'mount; df -k / /opt /Volumes/uvmwork 2> /dev/null; ls -la /opt /Volumes/uvmwork 2>&1 | head -20' 2>&1 | sed "s/^/INFO: [$2] guest: /"; }

uvm run -d --name rt "$IMG"; st=$?
uvm exec rt -- /bin/sh -c "/usr/local/uvm/uvm-init writable /opt && echo kept-$$ > /opt/uvm-kept.txt && echo work-$$ > /Volumes/uvmwork/uvm-kept.txt && sync"; kst=$?
guest rt written; host rt written
sleep 10; host rt "10 s later"
uvm stop rt; sst=$?
host rt stopped
echo "INFO: serial after the stop: $(tail -c 1500 "$store/instances/rt/logs/last-serial.log" 2>/dev/null | tr '\n' '|')"
uvm start rt; st2=$?
host rt started; guest rt started
out=$(uvm exec rt -- /bin/cat /opt/uvm-kept.txt /Volumes/uvmwork/uvm-kept.txt 2>&1); echo "INFO: read back: $(echo $out)"
echo "INFO: serial's disk lines: $(grep -h 'disks:\|uvmwork\|unmounted\|writable' "$store/instances/rt/logs/last-serial.log" 2>/dev/null | tr '\n' '|')"
check "files written outside -v folders survive uvm stop and uvm start (run $st, write $kst, stop $sst, start $st2)" '[ $st = 0 ] && [ $kst = 0 ] && [ $sst = 0 ] && [ $st2 = 0 ] && [ "$(echo $out)" = "kept-$$ work-$$" ]'
uvm stop rt > /dev/null; uvm rm -f rt

uvm run -d --name kt "$IMG"; st=$?
uvm exec kt -- /bin/sh -c "/usr/local/uvm/uvm-init writable /opt && echo first > /opt/uvm-kill-first.txt && sync"; wst=$?
sleep 3; host kt "written, before the kill"
uvm kill kt; kst=$?
host kt killed
out=$(uvm start kt 2>&1); sst=$?
echo "$out" | tail -3
check "a VM killed after writing to its system disk isn't started again with those writes (run $st, writable $wst, kill $kst, start $sst)" '[ $st = 0 ] && [ $wst = 0 ] && [ $kst = 0 ] && [ $sst != 0 ] && grep -q "writes-unclean" <<< "$out"'
uvm rm -f kt
fi

if part 3; then
cat > port-server.c <<'C'
#include <netinet/in.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

int main(int argc, char **argv) {
	int s = socket(AF_INET, SOCK_STREAM, 0), one = 1;
	struct sockaddr_in a = { .sin_family = AF_INET, .sin_port = htons(atoi(argv[1])), .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
	setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
	if (argc < 2 || bind(s, (struct sockaddr *)&a, sizeof(a)) || listen(s, 16)) { perror("port-server"); return 1; }
	for (;;) {
		char msg[64], buf[512];
		struct timeval tv = { 5, 0 };
		int c = accept(s, NULL, NULL);
		if (c < 0) continue;
		write(c, msg, snprintf(msg, sizeof(msg), "uvm-port-ok %s\n", argv[1]));
		shutdown(c, SHUT_WR);
		setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
		while (read(c, buf, sizeof(buf)) > 0) ;
		close(c);
	}
}
C
srv=(/Volumes/uvmwork/port-server 8081)
if cc -O2 -mmacosx-version-min=11.0 -o port-server port-server.c > port-server.log 2>&1; then
  codesign -s - -f port-server > /dev/null 2>&1; src=./port-server; echo "INFO: the guest's TCP server is port-server.c, built here"
elif [ -n "$node" ]; then
  src=$node; srv=(/Volumes/uvmwork/port-server -e 'require("net").createServer(s => s.end("uvm-port-ok 8081\n")).listen(8081, "127.0.0.1")')
  echo "INFO: no compiler ($(tail -1 port-server.log)); the guest's TCP server is the runner's Node"
else
  src=
fi
serve() { [ -n "$src" ] && uvm cp "$src" "$1:/Volumes/uvmwork/port-server" > /dev/null && uvm exec -d "$1" -- "${srv[@]}" > /dev/null; }
answer() { local i; for i in $(seq 100); do curl -s --http0.9 -m 5 "http://$1/" 2>/dev/null | grep -q "^uvm-port-ok 8081" && return 0; sleep 0.2; done; return 1; }
started() { local i n=0; for i in $(seq 100); do n=$(uvm logs pt 2>/dev/null | grep -c "^started-pt$"); [ "$n" -ge "$1" ] && break; sleep 0.2; done; echo "$n"; }
hp=$((20000 + RANDOM % 20000))
t0=$(python3 -c 'import time; print(time.time())')
uvm run -d --name pt -p "127.0.0.1:$hp:8081" "$IMG" -- /bin/sh -c 'echo started-pt; exec /bin/sleep 100000'; st=$?
check "run -d -p with a command ($(t "$t0") s)" '[ $st = 0 ]'
echo "INFO: recovery's nc: $(uvm exec pt -- /bin/sh -c 'ls /usr/bin/nc 2>&1' 2>&1)"
t0=$(python3 -c 'import time; print(time.time())')
serve pt && answer "127.0.0.1:$hp"; st=$?
check "a published port answers from the guest ($(t "$t0") s after the start of the server's copy)" '[ $st = 0 ]'
check "uvm port and uvm ps show it" '[ "$(uvm port pt 8081)" = "127.0.0.1:$hp" ] && uvm port pt | grep -qx "8081/tcp -> 127.0.0.1:$hp" && uvm ps | grep -q "127.0.0.1:$hp->8081/tcp"'
n=$(started 1)
check "the command's output is in uvm logs ($n time)" '[ "$n" = 1 ]'
t0=$(python3 -c 'import time; print(time.time())')
out=$(uvm run -d --name pt2 -p "127.0.0.1:$hp:8081" "$IMG" 2>&1); st=$?; s=$(t "$t0")
echo "$out"
check "a second VM is refused at once while one runs, exit $st ($s s)" '[ $st = 1 ] && grep -q "vm-running: another VM is running on this Mac" <<< "$out" && ! uvm ps -q | grep -qx pt2'
uvm rm -f pt2 > /dev/null 2>&1
t0=$(python3 -c 'import time; print(time.time())')
uvm restart pt; st=$?; s=$(t "$t0"); n=$(started 2)
check "restart runs the command again ($n times in uvm logs, $s s)" '[ $st = 0 ] && [ "$n" = 2 ]'
serve pt
check "the port answers after restart" 'answer "127.0.0.1:$hp"'
uvm stop pt; st=$?
check "a stopped instance publishes nothing" '[ $st = 0 ] && ! curl -s --http0.9 -m 2 "http://127.0.0.1:$hp/" | grep -q uvm-port-ok'
hold() { exec python3 -c 'import socket, sys, time
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
for i in range(100):
    try: s.bind(("127.0.0.1", int(sys.argv[1]))); break
    except OSError as e: err = e; time.sleep(0.1)
else: print("cannot hold the port: %s" % err, flush=True); sys.exit(1)
s.listen(); print("listening", flush=True); time.sleep(120)' "$1"; }
hl=$(mktemp)
hold "$hp" > "$hl" 2>&1 & holder=$!
for i in $(seq 100); do grep -q listening "$hl" 2> /dev/null && break; kill -0 $holder 2> /dev/null || break; sleep 0.1; done
check "a program on the Mac holds 127.0.0.1:$hp ($(cat "$hl"))" 'grep -q listening "$hl"'
t0=$(python3 -c 'import time; print(time.time())')
out=$(uvm start pt 2>&1); st=$?; s=$(t "$t0")
echo "$out"
check "start fails with port-taken while another program holds the port, exit $st ($s s)" '[ $st = 1 ] && grep -q "port-taken: cannot publish port 127.0.0.1:$hp" <<< "$out" && ! uvm ps -q | grep -qx pt'
kill $holder 2> /dev/null; wait $holder 2> /dev/null
t0=$(python3 -c 'import time; print(time.time())')
uvm start pt; st=$?; s=$(t "$t0"); n=$(started 3)
check "start runs the command again ($n times in uvm logs, $s s)" '[ $st = 0 ] && [ "$n" = 3 ]'
serve pt
check "start publishes the port again and it answers" '[ "$(uvm port pt 8081)" = "127.0.0.1:$hp" ] && answer "127.0.0.1:$hp"'
uvm stop pt; uvm rm pt
if [ -n "$node" ]; then
  uvm run -d --code-signing-checks --name cs "$IMG"; st=$?
  uvm cp "$node" cs:/Volumes/uvmwork/node
  out=$(perl -e 'alarm 60; exec @ARGV' uvm exec cs -- /Volumes/uvmwork/node -e "$nodejs" 2>&1); nst=$?
  echo "$out (exit $nst)"
  ls=$(uvm exec cs -- /bin/echo apple-ok 2>&1)
  check "--code-signing-checks: Apple's programs run, the developer-signed Node is refused without Apple's services (exit $nst)" '[ $st = 0 ] && [ "$ls" = apple-ok ] && [ $nst != 0 ] && ! grep -q "^node v" <<< "$out"'
  uvm stop cs; uvm rm cs
fi
fi
if part 1; then
hd=$(mktemp -d)
cp -R "$here/examples/recovery/." "$hd/"
sed -i '' 's/^from: recovery$/from: host/' "$hd/uvm.yaml"
echo "$(date -u +%H:%M:%S) step: uvm build of from: host"
t0=$(python3 -c 'import time; print(time.time())')
uvm build -t local/host-test "$hd" 2>&1 | stamp; st=${PIPESTATUS[0]}
check "from: host: build ($(t "$t0") s)" '[ $st = 0 ]'
out=$(uvm push --dry-run local/host-test 2>&1); st=$?
check "from: host: push --dry-run lists only the image's own disk" '[ $st = 0 ] && grep -q "uvmdata" <<< "$out" && ! grep -qiE "disk\.(img|map)|boot\.kc" <<< "$out"'
HIMG=local/host-test
if [ "$PUSH" = 1 ]; then
  t0=$(python3 -c 'import time; print(time.time())')
  uvm push local/host-test "$REF-host" 2>&1 | tee host-push.log; st=${PIPESTATUS[0]}
  check "from: host: push to $REF-host ($(t "$t0") s)" '[ $st = 0 ]'
  uvm rmi local/host-test
  t0=$(python3 -c 'import time; print(time.time())')
  uvm pull "$REF-host"; st=$?
  check "from: host: pull ($(t "$t0") s)" '[ $st = 0 ]'
  HIMG=$REF-host
fi
out=$(uvm run --rm --timing "$HIMG" -- /Volumes/uvmdata/bin/hello.sh 7 2>&1); st=$?
echo "$out"
check "from: host: run COMMAND: exit code 7 and output come back" '[ $st = 7 ] && grep -q "hello from macOS" <<< "$out"'
uvm rmi "$HIMG" > /dev/null 2>&1; rm -rf "$hd"
fi
uvm ls
exit $fail
