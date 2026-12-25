# The host's files with none of Apple's launchd jobs: how the bases change, what a start takes, and whether process 1 can become Apple's launchd
# (kill -USR1 1), with only our jobs. Then 40 programs at once as
# the first command (guest/early.c), with the VMM's change for pages without a hash and without it. The library cache signed in one part too (one). Sixteen starts, no network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1; "$B/mkbase.sh" rec > mkbase.log 2>&1 || { tail -20 mkbase.log; exit 1; }
unset NET; export LIMIT=60; mkdir -p log
P=/System/Library/xpc/launchd.plist; ls -l $P; plutil -convert xml1 -o - $P | awk '/^\t<key>/ {s = $0} /<key>Label<\/key>/ {n[s]++} END {for (s in n) print s, n[s]}'
plutil -convert xml1 -o - $P | awk '/^\t<key>/ {s = $0; k = 0; print s} s !~ /LaunchDaemons|LaunchAgents/ && /^\t+<(key|dict|array)>/ && ++k <= 14 {print substr($0, 1, 90)}' | head -60
for f in full small; do
  time WORK=$PWD/work-$f "$H/base-spec.sh" $f > spec-$f || exit 1
  plutil -p work-$f/launchd.plist | grep -c '"Label"'; plutil -p work-$f/launchd.plist | grep '^  "'; "$H/hostbase.sh" map $f; "$H/hostbase.sh" recipe $f
done; time "$H/hostbase.sh" map
cat > over.sh <<'S'
echo "jobs: $(ls /System/Library/LaunchDaemons /System/Library/LaunchAgents | grep -c plist), apple's: $(ls /System/Library/LaunchDaemons.uvm-disabled | wc -l), processes: $(ps ax | wc -l)"
kill -USR1 1; for i in $(seq 100); do sleep 0.1; [ "$(launchctl list 2> /dev/null | grep -c uvm)" -ge 1 ] && break; done
echo "launchd after $i tries: $(ps -p 1 -o comm=)"; launchctl list 2>&1 | head -20; ps ax -o pid,ppid,comm | head -30
S
live() { "$H/hostbase.sh" live "$VMDIR"; }
small() { FILES=small "$H/hostbase.sh" live "$VMDIR"; }
one() { CACHE_HASHES=code "$H/hostbase.sh" live "$VMDIR"; }
CACHE_HASHES=code "$H/hostbase.sh" map 2> /dev/null; ls "$("$H/hostbase.sh" map)" "$(CACHE_HASHES=code "$H/hostbase.sh" map)"
rec() { "$B/direct-boot.sh" rec/disk.img "$VMDIR"; }
ask() { python3 "$B/uvmctl.py" --vsock "vm-$1" exec --timeout 40 -- /bin/sh -c "$2" 2>&1 | sed "s/^/$1: /" | cut -c1-200; }
for r in 1 2; do for w in live one small rec; do
  boot $w-$r $w; [ $r = 1 ] || { ask $w-$r "$(cat over.sh)"; ask $w-$r 'echo "still answers, process 1: $(ps -p 1 -o comm=)"'; }; cp "vm-$w-$r/serial.log" "log/serial-$w-$r.log"; down $w-$r
done; done
for f in early early-kill; do printf 'file\t%s\t/usr/local/uvm/%s\t755\n' "$W/vmm/guest/build/$f" $f; done > early.spec; export EXTRA=$PWD/early.spec; "$H/hostbase.sh" map 2> /dev/null
early() { WEB="/usr/local/uvm/early $2" boot live-$1 live | grep "ROW\|commands wait" | cut -c1-120; tail -1 vm-live-$1/ready.json | cut -c1-900; ask live-$1 "dmesg | grep -c 'sending SIGKILL'"; down live-$1; }
for r in 1 2 3; do MORE_BOOT_ARGS=uvm.hold=0 UVM_VMM_KILL_UNSIGNED=1 early ends-$r $r; early goes-$r $r; done; early goes-4 4; early goes-5 5
