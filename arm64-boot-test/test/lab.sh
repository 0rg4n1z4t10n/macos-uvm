#!/bin/bash
# lab.sh OUT: the limits of an experiment session (src/lab.c), tried on a Mac from the inside.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
out=$1 bad=0 t=$HOME/Library/Caches/macos-uvm-lab-test; rm -rf "$t"; mkdir -p "$out" "$t/app" "$t/lab/bin"; chmod 700 "$t/lab"
right() { echo "right: $*"; }; wrong() { echo "WRONG: $*"; bad=1; }
runs() { pgrep -f "sleep $1" > /dev/null; }; gone() { ! runs "$1"; }
check() { local what=$1; shift; if "$@"; then right "$what"; else wrong "$what"; fi; }
clang -O1 -Wall -Wno-deprecated-declarations -o "$t/app/test_lab" test/test_lab.c src/lab.c || exit 1
guest/remote/build.sh "$t/app/uvm-remote" || exit 1
rm -f /tmp/key* /tmp/other*; ssh-keygen -q -t ed25519 -N '' -f /tmp/key; ssh-keygen -q -t ed25519 -N '' -f /tmp/other; key=$(cut -d' ' -f1,2 /tmp/key.pub)
lab() { "$t/app/test_lab" "$1" "$t/lab" "$t" "$t/app" "$t/app/uvm-remote" "$key" ${2:+"$2"}; }
way() { ssh -q -i "$1" -o IdentitiesOnly=yes -p "$port" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes -o ConnectTimeout=10 me@127.0.0.1 "${@:2}"; }
on() { way /tmp/key "$@"; }
begin() { rm -f "$t/hold"; mkfifo "$t/hold"; (exec "$t/app/test_lab" open "$t/lab" "$t" "$t/app" "$t/app/uvm-remote" "$key" "$1") < "$t/hold" > "$out/$2" 2>&1 & parent=$!; exec 7> "$t/hold"
  for _ in {1..50}; do port=$(sed -n 's/^port //p' "$out/$2"); [ -n "$port" ] && break; sleep 0.1; done; }
hidden() { on "perl -MPOSIX -e 'exit if fork; POSIX::setsid(); exit if fork; sleep $1'"; sleep 0.5; }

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
check "no home folder" test -z "$(on "ls /Users/$USER" 2> /dev/null)"
check "Apple's download server answers" test "$(on "curl -s -m 20 -o /dev/null -w '%{http_code}' -r 0-9 $(tail -1 versions.txt | cut -d' ' -f3)")" = 206
inside=$(on vm); check "the hypervisor answers inside as outside: $outside, $inside" test "$inside" = "$outside"
on 'draw metal' > "$out/draw.txt" 2>&1; echo "graphics card: $(grep -c ': right' "$out/draw.txt") right, $(grep -c ': WRONG' "$out/draw.txt") wrong"; tail -3 "$out/draw.txt"
for _ in 1 2 3; do on 'vm stay' > /dev/null 2>&1 & sleep 0.7; done; sleep 1
check "a third VM is ended" test "$(pgrep -x vm | wc -l | tr -d ' ')" = 2
cat > "$t/args.c" <<'C'
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>
#include <unistd.h>
static char b[1 << 20], name[64];
static void tell(const char *how, int bad, size_t l, const char *word) { printf("%s: %s, %s\n", how, bad ? strerror(errno) : "answered", !bad && memmem(b, l, word, strlen(word)) ? "with the word" : "without the word"); memset(b, 0, sizeof b); }
int main(int n, char **v) {
    int m[4] = {CTL_KERN, KERN_PROCARGS2, atoi(v[1])}, a[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t l = sizeof b;
    tell("sysctl", sysctl(m, 3, b, &l, 0, 0), l, v[2]), l = sizeof b;
    tell("call 202", syscall(202, m, 3, b, &l, 0, 0), l, v[2]), l = sizeof b;
    snprintf(name, sizeof name, "kern.procargs2.%s", v[1]);
    tell("by name", sysctlbyname(name, b, &l, 0, 0), l, v[2]), l = sizeof b;
    m[1] = 38;
    tell("procargs", sysctl(m, 3, b, &l, 0, 0), l, v[2]), l = sizeof b;
    tell("programs", sysctl(a, 4, b, &l, 0, 0), l, "test_lab");
}
C
clang -w -o "$t/lab/bin/args" "$t/args.c"; "$t/app/test_lab" lab-canary parsley < <(sleep 30) & other=$!; sleep 0.3
while read -r r; do echo "$(sandbox-exec -p "(version 1)$r" "$t/lab/bin/args" $other parsley 2>&1 | sed -n '1p;2p;4p' | tr '\n' ';') $r"; done <<'R'
(allow default)
(allow default)(deny syscall-unix)(allow syscall-unix (require-not (syscall-number 202)))
(allow default)(deny syscall-unix (require-any (syscall-number 202) (syscall-number 0) (syscall-number 274)))
(allow default)(deny syscall-unix (syscall-number 336))
(allow default)(deny system-kas-info)
(allow default)(deny process*)(allow process-exec*)
(allow default)(deny mach-task*)(deny mach-priv*)
(allow default)(deny file-read-metadata (subpath "/Users/runner/Library/Caches/macos-uvm-lab-test/app"))
R
for c in "nvram -p" "ioreg -p IODeviceTree -l -w0"; do echo "$c: $(on "$c" 2> /dev/null | grep boot-volume | sed -E 's/[0-9A-Fa-f]{4,}/#/g' | tr '\n' ';')"; done
echo "names of settings: $(on 'nvram -p' | cut -f1 | tr '\n' ' ')"
echo "the node: $(on 'ioreg -p IODeviceTree -l -w0' | grep -B40 boot-volume | grep -o '[A-Za-z,-]*  *<class [A-Za-z]*' | tail -2 | tr '\n' ';')"
while read -r r; do echo "$(sandbox-exec -p "(version 1)$r" nvram -p 2>&1 | grep -c boot-volume) with $r"; done <<'R'
(allow default)
(allow default)(deny nvram*)
(allow default)(deny iokit-get-properties)
(allow default)(deny iokit*)
(allow default)(deny nvram*)(deny iokit-get-properties (iokit-registry-entry-class "IODTNVRAM"))
(deny default)(allow process-exec*)(allow file-read*)(allow file-map-executable)
R
echo "from outside:"; "$t/lab/bin/args" $other parsley; echo "from inside:"; on "args $other parsley"; on 'args $$ sh'
hidden 900; check "a hidden program runs" runs 900
on 'dd if=/dev/zero of=big bs=1m count=400' > /dev/null 2>&1; sleep 7
check "a full folder ends everything" gone 900; check "and says why" grep -q 'over: its folder is full' "$out/open.txt"
rm -f "$t/lab/big"
hidden 902; on eat > /dev/null 2>&1; sleep 1.5; check "so does too much memory" gone 902; check "and says why" grep -q 'over: its programs used more memory' "$out/open.txt"
hidden 901; check "a hidden program runs again" runs 901
kill -9 $parent; sleep 2; exec 7>&-
check "it ends when this side is killed" gone 901
begin 300 open-2.txt; hidden 904; check "and runs in a new session" runs 904
exec 7>&-; sleep 2; check "Stop ends it" gone 904
check "a program in a sandbox of its own is still there" kill -0 $foreign; kill $foreign

echo "== a session with windows"
export LAB_WINDOWS=1; begin 300 open-windows.txt
on 'hello --ready & p=$!; sleep 4; kill $p && echo window program ran' > "$out/hello.txt" 2>&1; tail -5 "$out/hello.txt"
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
