#!/bin/bash
# lab.sh OUT: the limits of an experiment session (src/lab.c), tried on a Mac from the inside.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
out=$1 bad=0 t=$HOME/Library/Caches/macos-uvm-lab-test; rm -rf "$t"; mkdir -p "$out" "$t/app" "$t/lab/bin"; chmod 700 "$t/lab"
right() { echo "right: $*"; }; wrong() { echo "WRONG: $*"; bad=1; }
runs() { pgrep -f "sleep $1" > /dev/null; }; gone() { ! runs "$1"; }
check() { local what=$1; shift; if "$@"; then right "$what"; else wrong "$what"; fi; }
clang -O1 -Wall -Wno-deprecated-declarations -o "$t/app/test_lab" test/test_lab.c src/lab.c src/lab-count.c || exit 1
(cd guest/remote && CGO_ENABLED=0 go build -o "$t/app/uvm-remote" .) || exit 1
rm -f /tmp/key* /tmp/other*; ssh-keygen -q -t ed25519 -N '' -f /tmp/key; ssh-keygen -q -t ed25519 -N '' -f /tmp/other; key=$(cut -d' ' -f1,2 /tmp/key.pub)
lab() { "$t/app/test_lab" "$1" "$t/lab" "$t" "$t/app" "$t/app/uvm-remote" "$key" ${2:+"$2"}; }
way() { ssh -q -i "$1" -o IdentitiesOnly=yes -p "$port" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes -o ConnectTimeout=10 me@127.0.0.1 "${@:2}"; }
on() { way /tmp/key "$@"; }
begin() { rm -f "$t/hold"; mkfifo "$t/hold"; (exec "$t/app/test_lab" open "$t/lab" "$t" "$t/app" "$t/app/uvm-remote" "$key" "$1") < "$t/hold" > "$out/$2" 2>&1 & parent=$!; exec 7> "$t/hold"
  for _ in {1..50}; do port=$(sed -n 's/^port //p' "$out/$2"); [ -n "$port" ] && break; sleep 0.1; done; }
hidden() { on "perl -MPOSIX -e 'exit if fork; POSIX::setsid(); exit if fork; sleep $1'"; sleep 0.5; }

echo "== awake"; clang -O1 -Wall -fobjc-arc -o "$t/test_awake" test/test_awake.m src/awake.m -framework Foundation -framework IOKit && "$t/test_awake" || bad=1

echo "== the count"; clang -O1 -Wall -o "$t/test_count" test/test_lab_count_mac.c src/lab-count.c && "$t/test_count" "$t" || bad=1; rm -rf "$t/count"

echo "a secret" | pbcopy
echo "== without windows"; lab limits > "$out/limits.txt" 2>&1 || bad=1; cat "$out/limits.txt"
echo "== with windows"; LAB_WINDOWS=1 lab limits > "$out/limits-windows.txt" 2>&1 || bad=1; cat "$out/limits-windows.txt"
pbcopy < /dev/null

printf '<plist version="1.0"><dict><key>com.apple.security.hypervisor</key><true/></dict></plist>' > "$t/vm.plist"
cat > "$t/vm.c" <<'C'
#include <Hypervisor/Hypervisor.h>
#include <stdio.h>
#include <unistd.h>
#ifdef __arm64__
#define MAKE hv_vm_create(NULL)
#else
#define MAKE hv_vm_create(HV_VM_DEFAULT)
#endif
int main(int n, char **v) { printf("vm %#x\n", (unsigned)MAKE); fflush(stdout); if (n > 1) sleep(60); return 0; }
C
clang -o "$t/lab/bin/vm" "$t/vm.c" -framework Hypervisor && codesign -s - --force --entitlements "$t/vm.plist" "$t/lab/bin/vm"
clang -fobjc-arc -O1 -w -o "$t/lab/bin/hello" window/hello.m -framework AppKit -framework QuartzCore
clang -fobjc-arc -O1 -w -o "$t/lab/bin/draw" window/draw.m -framework AppKit -framework IOSurface -framework Metal -framework QuartzCore
printf '#include <stdlib.h>\n#include <string.h>\n#include <unistd.h>\nint main(void) { for (int i = 0; i < 40; i++) memset(malloc(50 << 20), i + 1, 50 << 20), usleep(50000); sleep(60); }\n' > "$t/eat.c"; clang -O0 -o "$t/lab/bin/eat" "$t/eat.c"
outside=$("$t/lab/bin/vm")

echo "== a session without windows"
sandbox-exec -p '(version 1)(allow default)' /bin/sleep 899 & foreign=$!
begin 300 open.txt
check "a command runs with the key" test "$(on 'echo $((6 * 7))')" = 42
check "another key gets nothing" test -z "$(way /tmp/other 'echo in' 2> /dev/null)"
check "a shell isn't given" test -z "$(echo echo in | on -T 2> /dev/null)"
echo "some data" | on 'cat > file'; check "a file arrives" grep -q "some data" "$t/lab/file"
check "the command is in the log" grep -q "cat > file" /tmp/lab.log
sleep 1; exec 7>&-; sleep 1; cp "$t/test_count" "$t/lab/bin/"; begin 4000 open-count.txt; on 'mkdir inside; test_count inside; rm -r inside' > "$out/count-inside.txt" 2>&1; cat "$out/count-inside.txt"; check "the count is as fair from the inside" grep -q "^right: 60 MB of the copy changed" "$out/count-inside.txt"; on 'rm -rf inside'; exec 7>&-; sleep 2; begin 300 open.txt
check "no home folder" test -z "$(on "ls /Users/$USER" 2> /dev/null)"
check "Apple's download server answers" test "$(on "curl -s -m 20 -o /dev/null -w '%{http_code}' -r 0-9 $(tail -1 versions.txt | cut -d' ' -f3)")" = 206
check "so does its signing service" test "$(on "curl -s -m 20 -o /dev/null -w '%{http_connect}' https://gs.apple.com/")" = 200
check "but only by https and by that name" test "$(on "curl -s -m 20 -o /dev/null -w '%{http_connect} ' https://gs.apple.com:80/ https://www.gs.apple.com/ https://gs.apple.com.example.com/; https_proxy= http_proxy= curl -s -m 5 -o /dev/null -w '%{http_code}' http://gs.apple.com/")" = "403 403 403 000"
check "its servers for recoveries answer, one of them by http alone" test "$(on "curl -s -m 20 -o /dev/null -w '%{http_connect} ' https://osrecovery.apple.com/ https://oscdn.apple.com/; curl -s -m 20 -p -x \$https_proxy -o /dev/null -w '%{http_connect}' http://oscdn.apple.com/")" = "200 403 200"
on 'ioreg -l -w0' | grep -oE '"[^"]+" = ' | sort | uniq -c | sort -rn > "$out/properties.txt"; echo "properties that can be read of macOS's devices: $(wc -l < "$out/properties.txt")"
check "some of the devices' properties can be read" grep -q '"IOClass"' "$out/properties.txt"
check "but none of a disk or of the machine" test -z "$(grep -E 'BSD Name|Characteristics|IOPlatform|IOMedia|Removable|IOMAC|IOObjectClass' "$out/properties.txt")"
inside=$(on vm); check "the hypervisor answers inside as outside: $outside, $inside" test "$inside" = "$outside"
on 'draw metal' > "$out/draw.txt" 2>&1; echo "graphics card: $(grep -c ': right' "$out/draw.txt") right, $(grep -c ': WRONG' "$out/draw.txt") wrong"; tail -3 "$out/draw.txt"
for _ in 1 2 3; do on 'vm stay' > /dev/null 2>&1 & sleep 0.7; done; sleep 1
check "three VMs run at once" test "$(pgrep -x vm | wc -l | tr -d ' ')" = 3
hidden 900; check "a hidden program runs" runs 900
answer() { on "curl -s -m 20 -o /dev/null -w '%{http_connect} %{http_code}' -r 0-9 $(tail -1 versions.txt | cut -d' ' -f3)"; }
on 'dd if=/dev/zero of=much bs=1m count=280' > /dev/null 2>&1; sleep 8; check "a nearly full folder gets no new download" test "$(answer)" = "507 000"
check "and says so" grep -q 'more than 90 % of that is used' "$out/open.txt"; check "what runs in it is ended" gone 900
check "but the session stays, and tells each command" test "$(on 'echo still here' 2>&1 | tr '\n' ' ')" = "The session's folder is more than 90 % full. What makes it grow is ended, and no new download begins until files are deleted. still here "
hidden 907; sleep 8; check "and what begins then may go on, to delete" runs 907
on 'rm much'; for _ in {1..15}; do grep -q "downloads may begin again" "$out/open.txt" && break; sleep 1; done; check "after a deletion downloads begin again" test "$(answer)" = "200 206"; hidden 900
for _ in 1 2 3; do grep -q over: "$out/open.txt" || on 'dd if=/dev/zero of=big bs=1m count=400' > /dev/null 2>&1; sleep 7; done
check "a full folder ends everything" gone 900; check "and says why" grep -q 'over: its folder is full' "$out/open.txt"
begin 300 open-full.txt; hidden 905; sleep 8
check "a session opens over its limit, and says so" grep -q 'that is too much' /tmp/lab.log; check "and what runs in it stays" runs 905
on 'dd if=/dev/zero of=more bs=1m count=60' > /dev/null 2>&1; sleep 7; check "but nothing may grow in it" gone 905
rm -f "$t/lab/more"; exec 7>&-; sleep 1; begin 300 open-room.txt; on 'rm -f big' > /dev/null 2>&1; hidden 906; sleep 7; check "after a deletion it goes on" runs 906
hidden 902; on eat > /dev/null 2>&1; sleep 1.5; check "too much memory ends what runs" gone 902; check "but the session stays, and tells the next command" grep -q 'of memory together, more than.*ended.*still here' <<< "$(on 'echo still here' 2>&1 | tr '\n' ' ')"
hidden 902; on eat > /dev/null 2>&1; sleep 1.5; check "right after that it ends the session" gone 902; check "and says why" grep -q 'over: its programs used more memory' "$out/open-room.txt"
hidden 901; check "a hidden program runs again" runs 901
kill -9 $parent; sleep 2; exec 7>&-
check "it ends when this side is killed" gone 901
begin 300 open-2.txt; hidden 904; check "and runs in a new session" runs 904
exec 7>&-; sleep 2; check "Stop ends it" gone 904
LAB_KEEP=100000000 begin 300 open-low.txt; hidden 910; sleep 9
check "on a nearly full disk what runs goes on" runs 910; check "the session can see it" test "$(on "cat $t/disk-short" 2> /dev/null)" = yes; check "and hears it with each command" grep -q "Mac's disk is nearly full" <<< "$(on true 2>&1)"
check "but it can't change that file" test -z "$(on "echo no > $t/disk-short && echo changed" 2> /dev/null)"; check "it gets no download" test "$(answer 2> /dev/null)" = "507 000"
on 'dd if=/dev/zero of=low bs=1m count=60' > /dev/null 2>&1; sleep 4; check "and what makes its folder grow is ended" gone 910; check "while the session stays open" test "$(on 'rm low; echo here' 2> /dev/null)" = here
exec 7>&-; sleep 2; check "after it the file says no" test "$(cat "$t/disk-short")" = no
check "a program in a sandbox of its own is still there" kill -0 $foreign; kill $foreign

echo "== a session with windows"
export LAB_WINDOWS=1; begin 300 open-windows.txt
on 'hello --ready' > "$out/hello.txt" 2>&1; check "a window of ours opens" grep -qE '^ *[0-9]+ hello layer 0 .*Width = [1-9][0-9]+' "$out/hello.txt"
on 'draw metal' > "$out/draw-windows.txt" 2>&1; echo "graphics card: $(grep -c ': right' "$out/draw-windows.txt") right, $(grep -c ': WRONG' "$out/draw-windows.txt") wrong"
exec 7>&-; sleep 2; unset LAB_WINDOWS

echo "== the folder"
begin 300 open-3.txt; echo canary > "$t/canary"
on "cd /; rm -rf $t/lab; rmdir $t/lab; ln -s $HOME $t/lab; mkdir $t/other" > /dev/null 2>&1
check "a program inside empties its folder but can't replace it" test -d "$t/lab" -a ! -L "$t/lab" -a ! -e "$t/other"
exec 7>&-; sleep 2; rm -rf "$t/lab"; mkdir "$t/elsewhere"; echo stays > "$t/elsewhere/file"; ln -s "$t/elsewhere" "$t/lab"
lab limits > "$out/link.txt" 2>&1; check "with a link in its place nothing starts" grep -q "isn't a folder of its own" "$out/link.txt"
begin 300 open-4.txt; check "nor a session" test -z "$port"; exec 7>&-
printf '#import <Foundation/Foundation.h>\nint main(int n, char **v) { return ![NSFileManager.defaultManager removeItemAtPath:@(v[1]) error:nil]; }\n' > "$t/remove.m"
mkdir "$t/cache"; mv "$t/lab" "$t/cache/lab"; clang -o "$t/remove" "$t/remove.m" -framework Foundation && "$t/remove" "$t/cache"
check "Remove Files takes the link and not what is behind it" test -f "$t/elsewhere/file" -a ! -e "$t/cache"

for f in open open-2 open-windows; do sed "s/^/  $f: /" "$out/$f.txt" | tail -25; done
log show --last 8m --style compact --predicate 'sender == "Sandbox" OR process == "kernel" AND eventMessage CONTAINS "deny("' 2> /dev/null | grep -o 'Sandbox: .*' | sed 's/([0-9]*)//' | sort | uniq -c | sort -rn | head -150 > "$out/denied.txt"
head -80 "$out/denied.txt"
[ $bad = 0 ] && echo "all right"; exit $bad
