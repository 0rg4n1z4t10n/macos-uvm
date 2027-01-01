#!/bin/bash
# `uvm run -p` and `-v` from the command line to the guest's agent, on Linux as root: uvm-start is stood in for by a
# program (test-ports-start.py) that runs the recovery base's agent on this machine as "the guest". Needs UVM_GUEST_AGENT.
set -u
here=$(cd "$(dirname "$0")" && pwd)
uvm=${UVM:-$here/../.build/debug/uvm}
UVM_HOME=$(mktemp -d /tmp/uvmports.XXXX); W=$(mktemp -d /tmp/uvmw.XXXX)
export UVM_HOME UVM_START=$here/test-ports-start.py UVM_WORK_DISK=0
fail=0
check() { if eval "$2" > "$W/out" 2>&1; then echo "PASS: $1"; else echo "FAIL: $1"; head -c 1500 "$W/out"; fail=1; fi; }
end() { rm -rf /tmp/uvm-$(id -u); mkdir -m 700 /tmp/uvm-$(id -u); for i in a b c d w; do "$uvm" rm -f $i; done > /dev/null 2>&1; [ -s "$W/pids" ] && kill $(cat "$W/pids") 2> /dev/null; rm -rf "$UVM_HOME" "$W" /tmp/guest-src /tmp/guest-look /Volumes/uvm-test-cfg /uvm-test-src; [ -z "${made:-}" ] || rm -f /sbin/mount_virtiofs; [ -z "${made_init:-}" ] || { rm -f /usr/local/uvm/uvm-init; rmdir /usr/local/uvm 2> /dev/null; }; }
trap end EXIT
[ -e /sbin/mount_virtiofs ] || { made=1; printf '#!/bin/sh\n[ -L "$2" ] && exit\nrmdir "$2" && ln -s "$(cat "/tmp/uvm-share-$1")" "$2"\n' > /sbin/mount_virtiofs; chmod 755 /sbin/mount_virtiofs; }
[ -e /usr/local/uvm/uvm-init ] || { made_init=1; mkdir -p /usr/local/uvm
	cat > /usr/local/uvm/uvm-init <<INIT; chmod 755 /usr/local/uvm/uvm-init; }
#!/bin/sh
case \$1 in
writable) shift; for f; do echo "\$f" >> "$W/writable"; mkdir -p "\$f" || exit 1; done ;;
share) shift; [ \$# -ge 2 ] && [ \$((\$# % 2)) = 0 ] || exit 64; echo "\$*" >> "$W/share"
	while [ \$# -ge 2 ]; do echo "\$2" >> "$W/writable"; mkdir -p "\$2" && /sbin/mount_virtiofs "\$1" "\$2" || exit 1; shift 2; done ;;
*) exit 64 ;;
esac
INIT
image() { # name [old: a base made before its agent had connect and refresh | nowritable: before it had writable | noshare: before share] [base kind]
	local d="$UVM_HOME/new"; mkdir -p "$d/boot"; truncate -s 1M "$d/disk.img"; echo kc > "$d/boot/boot.kc"; echo uuid > "$d/boot/boot-uuid"
	case ${2:-} in old) ;; nowritable) echo "put get started connect refresh" > "$d/boot/agent-features" ;;
		noshare) echo "put get started connect refresh writable" > "$d/boot/agent-features" ;;
		*) echo "put get started connect refresh writable share" > "$d/boot/agent-features" ;; esac
	echo '{"arch":"amd64","agent":true,"defaultUser":"root","memorySize":1073741824,"cpuCount":1,
	       "base":{"kind":"'"${3:-apple-recovery}"'","sha256":"00","size":1,"recipe":"r","layout":"hfs-kcboot"}}' > "$d/config.json"
	"$uvm" import "$d" "$1" > /dev/null || exit 1
	rm -rf "$d"
}
image local/x:1
image local/old:1 old
image local/nowritable:1 nowritable
image local/noshare:1 noshare
image local/oldhost:1 old host-files
mkdir -p "$W/src" "$W/look"; echo from-host > "$W/src/file"
web() { "$uvm" exec -d "$1" -- /bin/sh -c "cd $W/look && echo \$\$ >> $W/pids && exec python3 -m http.server $2 --bind 127.0.0.1"; }
fetch() { for _ in $(seq 50); do curl -sf -m 5 "http://$1/hello" && return; sleep 0.1; done; return 1; }
echo hello > "$W/look/hello"

check "a VM starts with ports and folders" '"$uvm" run -d --name a -p 18080:18081 -p 18082 -v "$W/src:/tmp/guest-src" -v "$W/look:/tmp/guest-look:ro" local/x:1 2> "$W/err" && ! grep -q "predates" "$W/err"'
web a 18081; web a 18082
check "the published port answers" 'fetch 127.0.0.1:18080 | grep hello'
check "uvm port prints it" '[ "$("$uvm" port a 18081)" = 127.0.0.1:18080 ]'
check "a port without a host port gets a free one" 'p=$("$uvm" port a 18082); echo "$p"; [ "${p##*:}" -gt 1023 ] && fetch "$p" | grep hello'
check "uvm port lists all" '"$uvm" port a | grep "^18081/tcp -> 127.0.0.1:18080$"'
check "uvm port of another port is not found" '"$uvm" port a 1; [ $? -eq 3 ]'
check "uvm ps shows the ports" '"$uvm" ps | grep "127.0.0.1:18080->18081/tcp, 127.0.0.1:"'
check "a port that is taken is named" '! "$uvm" run -d --name b -p 18080:80 local/x:1 2> "$W/err"; cat "$W/err"; grep -q "port-taken: cannot publish port 127.0.0.1:18080" "$W/err"'
check "the folder is mounted where asked" '[ "$("$uvm" exec a -- cat /tmp/guest-src/file)" = from-host ]'
check "both folders are made and mounted by one uvm-init share" 'cat "$W/share"; [ "$(grep -c . "$W/share")" = 1 ] && grep -Eq "^uvm-[^ ]+ /tmp/guest-src uvm-[^ ]+ /tmp/guest-look$" "$W/share"'
check "the guest writes to it" '"$uvm" exec a -- /bin/sh -c "echo from-guest > /tmp/guest-src/new" && grep from-guest "$W/src/new"'
check "the VMM is told which folder is read-only" 'cat "$W/shares"; grep -q "look:ro$" "$W/shares" && ! grep -q "src:ro$" "$W/shares"'
check "a stopped VM has no ports" '"$uvm" stop a; "$uvm" ps -a | grep "^a " | grep -v "18080"'
check "uvm start publishes them again" '"$uvm" start a && [ "$("$uvm" port a 18081)" = 127.0.0.1:18080 ]'
"$uvm" rm -f a
check "run --rm with a command sees the folder" 'rm -rf /tmp/guest-src; [ "$("$uvm" run --rm -v "$W/src:/tmp/guest-src" local/x:1 -- cat /tmp/guest-src/file)" = from-host ]'
check "a folder at a new path of the guest is made by uvm-init share before the mount" 'rm -f "$W/writable"; [ "$("$uvm" run --rm -v "$W/src:/uvm-test-src" local/x:1 -- cat /uvm-test-src/file)" = from-host ] && grep -qx /uvm-test-src "$W/writable"'
check "a tag alone is at /Volumes/TAG" '[ "$("$uvm" run --rm -v "$W/src:uvm-test-cfg:ro" local/x:1 -- cat /Volumes/uvm-test-cfg/file)" = from-host ]'
check "a missing folder is refused" '"$uvm" run --rm -v "$W/none:/tmp/x" local/x:1; [ $? -eq 3 ]'
check "an old base is noticed and made again before the VM starts" '! "$uvm" run --rm -v "$W/src:/tmp/guest-src" local/old:1 -- true 2> "$W/err"; cat "$W/err"; grep -q "predates shared folders (its agent lacks connect, refresh, writable and share): making the base again" "$W/err" && [ "$(grep -c predates "$W/err")" = 1 ] && ! "$uvm" ps -a | grep -q local/old'
check "a base whose agent lacks writable is made again" '! "$uvm" run --rm -v "$W/src:/tmp/guest-src" local/nowritable:1 -- true 2> "$W/err"; cat "$W/err"; grep -q "(its agent lacks writable and share): making the base again" "$W/err" && [ "$(grep -c predates "$W/err")" = 1 ]'
check "a base whose agent lacks only share is made again" '! "$uvm" run --rm -v "$W/src:/tmp/guest-src" local/noshare:1 -- true 2> "$W/err"; cat "$W/err"; grep -q "(its agent lacks share): making the base again" "$W/err" && [ "$(grep -c predates "$W/err")" = 1 ]'
check "an old base of this Mac's files is made again from them" '! "$uvm" run --rm -v "$W/src:/tmp/guest-src" local/oldhost:1 -- true 2> "$W/err"; cat "$W/err"; grep -q "predates shared folders" "$W/err" && grep -q "images from the host.s macOS run on Intel Macs" "$W/err" && ! grep -q "recovery-based images" "$W/err"'
check "an old base without -v runs as it is" '"$uvm" run --rm local/old:1 -- true 2> "$W/err" && ! grep -q predates "$W/err"'
check "UDP is refused" '"$uvm" run --rm -p 53:53/udp local/x:1 2>&1 | grep "only TCP"'
check "0.0.0.0 is passed on" 'rm -rf /tmp/guest-src; "$uvm" run -d --name c -p 0.0.0.0:18090:80 local/x:1 && [ "$("$uvm" port c 80)" = 0.0.0.0:18090 ]'
"$uvm" rm -f c
check "two folders for one place are refused" '"$uvm" run --rm -v "$W/src:/tmp/x" -v "$W/look:/tmp/x/" local/x:1 -- true; [ $? -eq 2 ]'
check "Apple silicon: uvm recovery base makes the base with uvm-start --make-base and keeps it as an image" 'UVM_VMM_ARCH=arm64 "$uvm" recovery base > "$W/arm64.txt" 2>&1 && grep -qx "recovery:arm64" "$W/arm64.txt" && "$uvm" inspect recovery:arm64 | grep -q "arm64-direct"'
check "Apple silicon: uvm run starts it with base.img and its files beside it, and returns the exit code" 'UVM_VMM_ARCH=arm64 "$uvm" run --rm recovery:arm64 -- /bin/sh -c "echo arm64-ok; exit 3" > "$W/arm64-run.txt" 2>&1; [ $? = 3 ] && grep -qx arm64-ok "$W/arm64-run.txt"'
check "Apple silicon: uvm recovery base --from takes a made base and runs nothing" '"$UVM_START" --make-base "$W/made" && UVM_VMM_ARCH=arm64 UVM_START=/bin/false "$uvm" recovery base --from "$W/made" local/made:arm64 > /dev/null 2>&1 && "$uvm" inspect local/made:arm64 | grep -q "arm64-direct"'
check "Apple silicon: uvm recovery base takes the downloads of the boot test app and says so" 'H=$(mktemp -d) && mkdir -p "$H/Library/Caches/macos-uvm-boot-test" && "$UVM_START" --make-base "$H/Library/Caches/macos-uvm-boot-test" && for f in trustcache.raw ramdisk.raw base.dmg; do echo x > "$H/Library/Caches/macos-uvm-boot-test/$f"; done && HOME=$H UVM_HOME=$H/uvm UVM_VMM_ARCH=arm64 "$uvm" recovery base > "$W/seed.txt" 2>&1 && grep -q "took .* files that the boot test app" "$W/seed.txt" && ! grep -q "downloading" "$W/seed.txt" && grep -q "^ready: uvm run" "$W/seed.txt"'
check "Apple silicon: an Intel Mac or Linux without UVM_VMM_ARCH refuses the image" '! "$uvm" run --rm recovery:arm64 -- true 2> "$W/arm64-no.txt" && grep -q "Apple silicon\|arm64" "$W/arm64-no.txt"'
check "Apple silicon: the base is made with room for what a VM writes (ROOM)" 'grep -qx "room 51200" "$UVM_HOME/cache/bases/arm64-direct/base-volume.txt"'
gone() { for p; do case $(ps -o stat= -p "$p" 2> /dev/null) in ''|Z*) ;; *) return 1 ;; esac; done; }
check "uvm stop ends a VMM that ignores the power-off, with what it started, and says so only then" 'TEST_STUCK=$W/stuck UVM_VMM_KILL_AFTER=2 "$uvm" run -d --name stuck local/x:1 > /dev/null && sleep 1 && "$uvm" stop stuck && sleep 0.5 && gone $(cat "$W/stuck") && "$uvm" rm stuck > /dev/null'
check "a start whose guest never answers ends its VMM too" 'TEST_STUCK=$W/stuck2 TEST_SILENT=1 UVM_VMM_KILL_AFTER=2 UVM_START_TIMEOUT=3 "$uvm" run --rm local/x:1 -- true 2> /dev/null; [ -s "$W/stuck2" ] && sleep 0.5 && gone $(cat "$W/stuck2")'
check "a VMM that publishes nothing is refused" '! TEST_OLD_VMM=1 "$uvm" run --rm -p 18095:80 local/x:1 -- true 2> "$W/err"; cat "$W/err"; grep -q "port-not-published" "$W/err"'
mark() { python3 - "$1" "$2" <<'P'
import sys
path, text = sys.argv[1:]
with open(path, "r+b") as f:
    f.seek(-32, 2)
    pages = (int.from_bytes(f.read(32)[8:16], "little") + 4095) // 4096
    f.seek(0); f.write(text.encode())
    f.seek(pages * 4096); bit = f.read(1)[0] | 1
    f.seek(pages * 4096); f.write(bytes([bit]))
P
}
ainst="$UVM_HOME/instances/aw"
check "Apple silicon: the guest's changes to the system disk go to the instance's disk.writes" 'UVM_VMM_ARCH=arm64 "$uvm" run -d --name aw recovery:arm64 && [ "$(cat /tmp/uvm-0/*/writes-path)" = "$ainst/disk.writes" ] && [ -s "$ainst/disk.writes.json" ]'
mark "$ainst/disk.writes" arm64-kept
check "Apple silicon: disk.writes is kept across stop and start" 'UVM_VMM_ARCH=arm64 "$uvm" stop aw && UVM_VMM_ARCH=arm64 "$uvm" start aw && [ "$(head -c 10 "$ainst/disk.writes")" = arm64-kept ] && ! grep -q "starting anew" /tmp/uvm-0/*/vmm.err'
check "Apple silicon: a VM turned off by uvm kill after it wrote isn't started again with those writes" 'UVM_VMM_ARCH=arm64 "$uvm" kill aw && ! UVM_VMM_ARCH=arm64 "$uvm" start aw 2> "$W/err"; cat "$W/err"; grep -q "writes-unclean: instance aw" "$W/err"'
UVM_VMM_ARCH=arm64 "$uvm" rm -f aw > /dev/null
check "Apple silicon: push refuses an image on this base, whose files uvm can't list yet" '! UVM_VMM_ARCH=arm64 "$uvm" push --dry-run recovery:arm64 2> "$W/err"; cat "$W/err"; grep -q "base-unlisted: push of images on the Apple silicon base isn.t there yet" "$W/err"'
python3 - "$UVM_HOME" "$W" <<'P'
import glob, json, sys
for path in glob.glob(sys.argv[1] + "/images/*/image.json"):
    meta = json.load(open(path))
    meta["run"] = {"ports": [{"address": "127.0.0.1", "hostPort": 18070, "guestPort": 81}, {"address": "127.0.0.1", "hostPort": 18071, "guestPort": 82}], "shares": []}
    json.dump(meta, open(path, "w"))
P
check "uvm.yaml's ports are used, said, and -p goes first" '"$uvm" run -d --name d -p 18072:82 local/x:1 2> "$W/err" && grep -q "uvm.yaml local/x:1 was built from: -p 127.0.0.1:18070:81$" "$W/err" && [ "$("$uvm" port d | sort | tr "\n" " ")" = "81/tcp -> 127.0.0.1:18070 82/tcp -> 127.0.0.1:18072 " ]'
"$uvm" rm -f d > /dev/null
inst=$UVM_HOME/instances/w
check "the VMM keeps the guest's changes to the system disk in the instance's folder" '"$uvm" run -d --name w local/x:1 && [ "$(cat /tmp/uvm-0/*/writes-path)" = "$inst/disk.writes" ] && [ -s "$inst/disk.writes.json" ]'
mark "$inst/disk.writes" kept-across-start
check "disk.writes is kept across stop and start" '"$uvm" stop w && [ -s "$inst/disk.writes" ] && "$uvm" start w && [ "$(head -c 17 "$inst/disk.writes")" = kept-across-start ] && ! grep -q "starting anew" /tmp/uvm-0/*/vmm.err'
check "and across restart" '"$uvm" restart w && [ "$(head -c 17 "$inst/disk.writes")" = kept-across-start ]'
"$uvm" stop w > /dev/null
touch -d 2001-01-01 "$inst/disk.img"
check "a start on a base disk that changed is refused and keeps disk.writes" '! "$uvm" start w 2> "$W/err"; cat "$W/err"; grep -q "writes-mismatch: instance w has 4 KiB of changes to the system disk, made on a base disk that has changed since" "$W/err" && grep -q "uvm rm w" "$W/err" && [ "$(head -c 17 "$inst/disk.writes")" = kept-across-start ]'
check "uvm rm deletes it" '"$uvm" rm w && [ ! -e "$inst" ]'
check "a new instance of the same name starts with none" '"$uvm" run -d --name w local/x:1 && [ "$(head -c 17 "$inst/disk.writes" | tr -d "\0")" = "" ]'
mark "$inst/disk.writes" written-before-kill
check "a running VM has its marker" '[ -s "$inst/running" ]'
check "a VM turned off by uvm kill after it wrote to its system disk isn't started again with those writes" '"$uvm" kill w && [ -e "$inst/running" ] && ! "$uvm" start w 2> "$W/err"; cat "$W/err"; grep -q "writes-unclean: instance w was turned off without syncing its disks (uvm kill, uvm stop -f, or uvm or this Mac ended while it ran) after it had written 4 KiB to its system disk" "$W/err" && grep -q "\`uvm rm w\` and \`uvm run\` again start fresh" "$W/err" && grep -q "delete $inst/disk.writes" "$W/err" && [ "$(head -c 19 "$inst/disk.writes")" = written-before-kill ]'
check "after disk.writes is deleted as the message says, it starts" 'rm "$inst/disk.writes" && "$uvm" start w && "$uvm" exec w -- true'
mark "$inst/disk.writes" written-before-stop
check "a stop that synced clears the marker, and the next start keeps the writes" '"$uvm" stop w && [ ! -e "$inst/running" ] && "$uvm" start w && [ "$(head -c 19 "$inst/disk.writes")" = written-before-stop ]'
"$uvm" rm -f w > /dev/null
check "run --rm deletes it" '"$uvm" run --rm --name e local/x:1 -- /bin/sh -c "test -s $UVM_HOME/instances/e/disk.writes" && [ ! -e "$UVM_HOME/instances/e" ]'
rm -rf /tmp/uvm-0; mkdir -p "$W/elsewhere"; ln -s "$W/elsewhere" /tmp/uvm-0
check "a symbolic link at /tmp/uvm-UID is refused" '! "$uvm" run --rm local/x:1 -- true 2> "$W/err"; cat "$W/err"; grep -q "unsafe-run-folder: /tmp/uvm-0 is a symbolic link" "$W/err" && [ -z "$(ls "$W/elsewhere")" ]'
rm /tmp/uvm-0; mkdir -m 700 /tmp/uvm-0; chown 4321 /tmp/uvm-0
check "someone else's /tmp/uvm-UID is refused" '! "$uvm" run --rm local/x:1 -- true 2> "$W/err"; cat "$W/err"; grep -q "unsafe-run-folder: /tmp/uvm-0 belongs to user 4321" "$W/err"'
chown 0 /tmp/uvm-0; chmod 777 /tmp/uvm-0
check "a /tmp/uvm-UID that others can open is refused" '! "$uvm" run --rm local/x:1 -- true 2> "$W/err"; cat "$W/err"; grep -q "can be opened by others (mode 777)" "$W/err"'
rm -rf /tmp/uvm-0
check "a missing /tmp/uvm-UID is made, mode 700" '"$uvm" run --rm local/x:1 -- true && [ "$(stat -c %a /tmp/uvm-0)" = 700 ]'
exit $fail
