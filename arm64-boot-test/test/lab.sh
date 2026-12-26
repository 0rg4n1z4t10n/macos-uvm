#!/bin/bash
# lab.sh OUT: the limits of an experiment session (src/lab.c), tried on a Mac from the inside.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
out=$1 bad=0 t=$HOME/Library/Caches/macos-uvm-lab-test; mkdir -p "$out" "$t/app" "$t/lab/bin"
right() { echo "right: $*"; }; wrong() { echo "WRONG: $*"; bad=1; }
runs() { pgrep -f "sleep $1" > /dev/null; }; gone() { ! runs "$1"; }
check() { local what=$1; shift; if "$@"; then right "$what"; else wrong "$what"; fi; }
clang -O1 -Wall -Wno-deprecated-declarations -o "$t/app/test_lab" test/test_lab.c src/lab.c || exit 1
(cd guest/remote && CGO_ENABLED=0 go build -o "$t/app/uvm-remote" .) || exit 1
rm -f /tmp/key /tmp/key.pub; ssh-keygen -q -t ed25519 -N '' -f /tmp/key; key=$(cut -d' ' -f1,2 /tmp/key.pub)
lab() { "$t/app/test_lab" "$1" "$t/lab" "$t" "$t/app" "$t/app/uvm-remote" "$key" ${2:+"$2"}; }
echo "a secret" | pbcopy
lab limits > "$out/limits.txt" 2>&1 || bad=1
cat "$out/limits.txt"; pbcopy < /dev/null

printf '<plist version="1.0"><dict><key>com.apple.security.hypervisor</key><true/></dict></plist>' > "$t/vm.plist"
cat > "$t/vm.c" <<'C'
#include <Hypervisor/Hypervisor.h>
#include <stdio.h>
#include <unistd.h>
int main(int n, char **v) { printf("vm %#x\n", (unsigned)hv_vm_create(NULL)); fflush(stdout); if (n > 1) sleep(60); return 0; }
C
clang -o "$t/lab/bin/vm" "$t/vm.c" -framework Hypervisor && codesign -s - --force --entitlements "$t/vm.plist" "$t/lab/bin/vm"
clang -fobjc-arc -O1 -w -o "$t/lab/bin/hello" window/hello.m -framework AppKit -framework QuartzCore
clang -fobjc-arc -O1 -w -o "$t/lab/bin/draw" window/draw.m -framework AppKit -framework IOSurface -framework Metal -framework QuartzCore
outside=$("$t/lab/bin/vm")

mkfifo "$t/hold"; lab open 300 < "$t/hold" > "$out/open.txt" 2>&1 & parent=$!; exec 7> "$t/hold"; sleep 1
port=$(sed -n 's/^port //p' "$out/open.txt")
on() { ssh -q -i /tmp/key -p "$port" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes me@127.0.0.1 "$@"; }
check "a command runs with the key" test "$(on 'echo $((6 * 7))')" = 42
ssh-keygen -q -t ed25519 -N '' -f /tmp/other <<< y > /dev/null
check "another key gets nothing" bash -c "! ssh -q -i /tmp/other -o IdentitiesOnly=yes -p $port -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes me@127.0.0.1 true"
check "a shell isn't given" bash -c "! echo echo in | ssh -q -T -i /tmp/key -p $port -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes me@127.0.0.1 2> /dev/null | grep -q in"
echo "some data" | on 'cat > file'; check "a file arrives" grep -q "some data" "$t/lab/file"
check "the command is in the log" grep -q "cat > file" /tmp/lab.log
check "no home folder" bash -c "! ssh -q -i /tmp/key -p $port -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes me@127.0.0.1 'ls /Users/$USER'"
check "Apple's download server answers" test "$(on 'curl -s -m 20 -o /dev/null -w "%{http_code}" -r 0-9 https://updates.cdn-apple.com/2026FallFCS/b4fd2908-58c9-4027-b19b-0a631089ba22/UniversalMac_27.3.1_26C91_Restore.ipsw')" = 206
inside=$(on vm); check "the hypervisor answers inside as outside: $outside, $inside" test "$inside" = "$outside"
on 'draw metal' > "$out/draw.txt" 2>&1; echo "graphics card: $(grep -c ': right' "$out/draw.txt") right, $(grep -c ': WRONG' "$out/draw.txt") wrong"; tail -3 "$out/draw.txt"
on 'hello --ready & p=$!; sleep 4; kill $p && echo window program ran' > "$out/hello.txt" 2>&1; tail -5 "$out/hello.txt"
for _ in 1 2 3; do on 'vm stay' > /dev/null 2>&1 & sleep 0.7; done; sleep 1
check "a third VM is ended" test "$(pgrep -f 'vm stay' -u "$USER" | xargs -n1 ps -o comm= -p | grep -c '/vm$')" = 2
on 'perl -MPOSIX -e "exit if fork; POSIX::setsid(); exit if fork; sleep 900"' ; sleep 0.5
check "a hidden program runs" runs 900
on 'dd if=/dev/zero of=big bs=1m count=400' > /dev/null 2>&1; sleep 7
check "a full folder ends everything" gone 900; check "and says why" grep -q 'over: its folder is full' "$out/open.txt"
rm -f "$t/lab/big"
on 'perl -MPOSIX -e "exit if fork; POSIX::setsid(); exit if fork; sleep 901"' ; sleep 0.5
check "a hidden program runs again" runs 901
kill -9 $parent; sleep 2
check "it ends when this side is killed" gone 901
exec 7>&-
sed 's/^/  /' "$out/open.txt" | tail -40
log show --last 5m --style compact --predicate 'sender == "Sandbox" OR process == "kernel" AND eventMessage CONTAINS "deny("' 2> /dev/null | grep -o 'Sandbox: .*' | sed 's/([0-9]*)//' | sort | uniq -c | sort -rn | head -120 > "$out/denied.txt"
head -70 "$out/denied.txt"
[ $bad = 0 ] && echo "all right"; exit $bad
