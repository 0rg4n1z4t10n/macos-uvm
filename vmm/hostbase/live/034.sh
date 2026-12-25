# 033 once more: that session took a new base-spec.sh beside an older hostfs.
# The host's files with a link /System/Library/BaseSystem that leads somewhere only once launchd takes over (init.c, base-spec.sh): does launchd run,
# do commands and our own jobs go on, does one of Apple's jobs start (trustd, for codesign -v), and what does a start take? Five starts, no network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1; [ -s rec/disk.img ] || "$B/mkbase.sh" rec > mkbase.log 2>&1 || { tail -20 mkbase.log; exit 1; }
unset NET; export LIMIT=60; mkdir -p log; "$H/hostbase.sh" map 2>&1 | tail -1; FILES=small "$H/hostbase.sh" map 2>&1 | tail -1
live() { "$H/hostbase.sh" live "$VMDIR"; }
small() { FILES=small "$H/hostbase.sh" live "$VMDIR"; }
rec() { "$B/direct-boot.sh" rec/disk.img "$VMDIR"; }
ask() { python3 "$B/uvmctl.py" --vsock "vm-$1" exec --timeout 60 -- /bin/sh -c "$2" 2>&1 | sed "s/^/$1: /" | cut -c1-180; }
over() { local t=$1; boot $t ${t%%-*} | grep ROW | cut -c1-60
  ask $t 'echo "before: $(ls -d /System/Library/BaseSystem/ 2>&1 | tail -1), process 1 $(ps -p 1 -o comm=)"; kill -USR1 1; sleep 8'
  ask $t 'i=0; until launchctl print system > /tmp/s 2>&1 || [ $i = 40 ]; do i=$((i + 1)); sleep 0.5; done; echo "after: $(ps -p 1 -o comm=), $(grep -c com.github.uvm /tmp/s) lines about our jobs, $(ps ax | wc -l) processes, $(sw_vers -buildVersion)"; D=/System/Library/LaunchDaemons.uvm-disabled
sign() { codesign -v /bin/ls & p=$!; i=0; while kill -0 $p 2> /dev/null && [ $i -lt 40 ]; do i=$((i + 1)); sleep 0.5; done; kill $p 2> /dev/null; wait $p; echo "codesign -v $1: $?, $i halves of a second"; }
sign without; for j in trustd MobileFileIntegrity bsd.dirhelper; do [ -f $D/com.apple.$j.plist ] && { cp $D/com.apple.$j.plist /tmp/; chown 0:0 /tmp/com.apple.$j.plist; chmod 644 /tmp/com.apple.$j.plist; launchctl bootstrap system /tmp/com.apple.$j.plist; echo "$j: $?"; }; done; sleep 1; sign with; ps ax -o pid,ppid,stat,comm | tail -12; launchctl list | grep -v "^PID" | head -8'
  cp "vm-$t/serial.log" "log/serial-over-$t.log"; [ -z "${BOOT_ARGS:-}" ] || tr -d '\r' < "vm-$t/serial.log" | grep -v "^$" | grep -a "launchd|\|panic" | cut -c1-200 | head -40; down $t; }
over live-1; over small-1; over rec-1; over live-2
BOOT_ARGS="serial=3 -v delay_above_gb=1 nbuf=1024 lq_nslots=2" over live-serial
