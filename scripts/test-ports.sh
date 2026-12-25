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
end() { for i in a b c d; do "$uvm" rm -f $i; done > /dev/null 2>&1; [ -s "$W/pids" ] && kill $(cat "$W/pids") 2> /dev/null; rm -rf "$UVM_HOME" "$W" /tmp/guest-src /tmp/guest-look /Volumes/uvm-test-cfg /uvm-test-src; [ -z "${made:-}" ] || rm -f /sbin/mount_virtiofs; [ -z "${made_init:-}" ] || { rm -f /usr/local/uvm/uvm-init; rmdir /usr/local/uvm 2> /dev/null; }; }
trap end EXIT
[ -e /sbin/mount_virtiofs ] || { made=1; printf '#!/bin/sh\n[ -L "$2" ] && exit\nrmdir "$2" && ln -s "$(cat "/tmp/uvm-share-$1")" "$2"\n' > /sbin/mount_virtiofs; chmod 755 /sbin/mount_virtiofs; }
[ -e /usr/local/uvm/uvm-init ] || { made_init=1; mkdir -p /usr/local/uvm
	printf '#!/bin/sh\n[ "$1" = writable ] || exit 64\nshift\nfor f; do echo "$f" >> "%s/writable"; mkdir -p "$f" || exit 1; done\n' "$W" > /usr/local/uvm/uvm-init; chmod 755 /usr/local/uvm/uvm-init; }
image() { # name [old: a base made before its agent had connect and refresh | nowritable: before it had writable] [base kind]
	local d="$UVM_HOME/new"; mkdir -p "$d/boot"; : > "$d/disk.img"; echo kc > "$d/boot/boot.kc"; echo uuid > "$d/boot/boot-uuid"
	case ${2:-} in old) ;; nowritable) echo "put get started connect refresh" > "$d/boot/agent-features" ;;
		*) echo "put get started connect refresh writable" > "$d/boot/agent-features" ;; esac
	echo '{"arch":"amd64","agent":true,"defaultUser":"root","memorySize":1073741824,"cpuCount":1,
	       "base":{"kind":"'"${3:-apple-recovery}"'","sha256":"00","size":1,"recipe":"r","layout":"hfs-kcboot","cacheHashes":"code"}}' > "$d/config.json"
	"$uvm" import "$d" "$1" > /dev/null || exit 1
	rm -rf "$d"
}
image local/x:1
image local/old:1 old
image local/nowritable:1 nowritable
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
check "the guest writes to it" '"$uvm" exec a -- /bin/sh -c "echo from-guest > /tmp/guest-src/new" && grep from-guest "$W/src/new"'
check "the VMM is told which folder is read-only" 'cat "$W/shares"; grep -q "look:ro$" "$W/shares" && ! grep -q "src:ro$" "$W/shares"'
check "a stopped VM has no ports" '"$uvm" stop a; "$uvm" ps -a | grep "^a " | grep -v "18080"'
check "uvm start publishes them again" '"$uvm" start a && [ "$("$uvm" port a 18081)" = 127.0.0.1:18080 ]'
"$uvm" rm -f a
check "run --rm with a command sees the folder" 'rm -rf /tmp/guest-src; [ "$("$uvm" run --rm -v "$W/src:/tmp/guest-src" local/x:1 -- cat /tmp/guest-src/file)" = from-host ]'
check "a folder at a new path of the guest is made by uvm-init writable before the mount" 'rm -f "$W/writable"; [ "$("$uvm" run --rm -v "$W/src:/uvm-test-src" local/x:1 -- cat /uvm-test-src/file)" = from-host ] && grep -qx /uvm-test-src "$W/writable"'
check "a tag alone is at /Volumes/TAG" '[ "$("$uvm" run --rm -v "$W/src:uvm-test-cfg:ro" local/x:1 -- cat /Volumes/uvm-test-cfg/file)" = from-host ]'
check "a missing folder is refused" '"$uvm" run --rm -v "$W/none:/tmp/x" local/x:1; [ $? -eq 3 ]'
check "an old base is noticed and made again before the VM starts" '! "$uvm" run --rm -v "$W/src:/tmp/guest-src" local/old:1 -- true 2> "$W/err"; cat "$W/err"; grep -q "predates shared folders (its agent lacks connect, refresh and writable): making the base again" "$W/err" && [ "$(grep -c predates "$W/err")" = 1 ] && ! "$uvm" ps -a | grep -q local/old'
check "a base whose agent lacks only writable is made again" '! "$uvm" run --rm -v "$W/src:/tmp/guest-src" local/nowritable:1 -- true 2> "$W/err"; cat "$W/err"; grep -q "(its agent lacks writable): making the base again" "$W/err" && [ "$(grep -c predates "$W/err")" = 1 ]'
check "an old base of this Mac's files is made again from them" '! "$uvm" run --rm -v "$W/src:/tmp/guest-src" local/oldhost:1 -- true 2> "$W/err"; cat "$W/err"; grep -q "predates shared folders" "$W/err" && grep -q "images from the host.s macOS run on Intel Macs" "$W/err" && ! grep -q "recovery-based images" "$W/err"'
check "an old base without -v runs as it is" '"$uvm" run --rm local/old:1 -- true 2> "$W/err" && ! grep -q predates "$W/err"'
check "UDP is refused" '"$uvm" run --rm -p 53:53/udp local/x:1 2>&1 | grep "only TCP"'
check "0.0.0.0 is passed on" 'rm -rf /tmp/guest-src; "$uvm" run -d --name c -p 0.0.0.0:18090:80 local/x:1 && [ "$("$uvm" port c 80)" = 0.0.0.0:18090 ]'
"$uvm" rm -f c
check "two folders for one place are refused" '"$uvm" run --rm -v "$W/src:/tmp/x" -v "$W/look:/tmp/x/" local/x:1 -- true; [ $? -eq 2 ]'
check "a VMM that publishes nothing is refused" '! TEST_OLD_VMM=1 "$uvm" run --rm -p 18095:80 local/x:1 -- true 2> "$W/err"; cat "$W/err"; grep -q "port-not-published" "$W/err"'
python3 - "$UVM_HOME" "$W" <<'P'
import glob, json, sys
for path in glob.glob(sys.argv[1] + "/images/*/image.json"):
    meta = json.load(open(path))
    meta["run"] = {"ports": [{"address": "127.0.0.1", "hostPort": 18070, "guestPort": 81}, {"address": "127.0.0.1", "hostPort": 18071, "guestPort": 82}], "shares": []}
    json.dump(meta, open(path, "w"))
P
check "uvm.yaml's ports are used, said, and -p goes first" '"$uvm" run -d --name d -p 18072:82 local/x:1 2> "$W/err" && grep -q "uvm.yaml local/x:1 was built from: -p 127.0.0.1:18070:81$" "$W/err" && [ "$("$uvm" port d | sort | tr "\n" " ")" = "81/tcp -> 127.0.0.1:18070 82/tcp -> 127.0.0.1:18072 " ]'
"$uvm" rm -f d > /dev/null
cache() { : > "$W/env"; TEST_ENV_LOG=$W/env "$uvm" run --rm local/x:1 -- true 2> "$W/err"; local rc=$?; cat "$W/err"; return $rc; }
check "a base with one signature starts with the cache check on" 'cache && grep -qx UVM_VMM_CACHE_LATER=0 "$W/env"'
for dir in "$UVM_HOME"/images/*/boot; do echo '{"format": 1, "volume": "X", "cache_hashes": "all,later",' > "$dir/image.json"; done
check "the base's image.json goes first: two parts turn it off" 'cache && grep -qx UVM_VMM_CACHE_LATER=1 "$W/env"'
check "the caller's own UVM_VMM_CACHE_LATER is kept" ': > "$W/env"; UVM_VMM_CACHE_LATER=0 TEST_ENV_LOG=$W/env "$uvm" run --rm local/x:1 -- true && grep -qx UVM_VMM_CACHE_LATER=0 "$W/env"'
rm -f "$UVM_HOME"/images/*/boot/image.json
python3 - "$UVM_HOME" <<'P'
import glob, json, sys
for path in glob.glob(sys.argv[1] + "/images/*/config.json"):
    config = json.load(open(path))
    config["base"].pop("cacheHashes", None)
    json.dump(config, open(path, "w"))
P
check "a base that doesn't say how its cache is signed (0.0.5's and 0.0.6's) starts with the cache check on" 'cache && grep -qx UVM_VMM_CACHE_LATER=0 "$W/env"'
python3 - "$UVM_HOME" <<'P'
import glob, json, sys
for path in glob.glob(sys.argv[1] + "/images/*/config.json"):
    config = json.load(open(path))
    config["base"].update({"kind": "host-files", "cacheHashes": "later", "selection": "full", "kernel": "00"})
    json.dump(config, open(path, "w"))
P
check "a from: host base, its cache signed in two parts, starts with the cache check off" 'cache && grep -qx UVM_VMM_CACHE_LATER=1 "$W/env"'
exit $fail
