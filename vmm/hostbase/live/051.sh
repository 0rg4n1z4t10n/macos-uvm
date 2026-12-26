# macOS 26 on the host's files: 40 programs at once as the first command, then launchd's takeover (does the VM go on, are recovery's folders there), and codesign -v with
# the three services it needs. Five starts, no network. Everything after the takeover is asked by new commands.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; beacon; build || exit 1; unset NET; export LIMIT=60; mkdir -p log; [ -s log/warm-host.txt ] && export WARM=$OUT/log/warm-host.txt
live() { "$H/hostbase.sh" live "$VMDIR"; }
small() { FILES=small "$H/hostbase.sh" live "$VMDIR"; }
ask() { python3 "$B/uvmctl.py" --vsock "vm-$1" exec --timeout "${3:-40}" -- /bin/sh -c "$2" 2>&1 | sed "s/^/$1: /" | cut -c1-200; }
printf 'file\t%s\t/usr/local/uvm/early\t755\n' "$W/vmm/guest/build/early" > early.spec
for r in 1 2 3; do EXTRA=$PWD/early.spec WEB="/usr/local/uvm/early $r" boot live-e$r live | grep "ROW\|commands wait" | cut -c1-120; tail -1 vm-live-e$r/ready.json | cut -c1-500; ask live-e$r "dmesg | grep -c 'sending SIGKILL'"; down live-e$r; done
cat > signing.sh <<'G'
D=/System/Library/LaunchDaemons.uvm-disabled; id _trustd; ls -ld /private/var/protected/trustd/private /System/Volumes/Data/Library/Keychains
for j in com.apple.trustd com.apple.MobileFileIntegrity com.apple.bsd.dirhelper; do cp $D/$j.plist /tmp/ || continue; chown 0:0 /tmp/$j.plist; chmod 644 /tmp/$j.plist; launchctl bootstrap system /tmp/$j.plist; echo "$j: $?"; done
codesign -v /bin/ls; a=$?; cp /bin/ls /tmp/changed; perl -0pi -e 's/usage: ls/usage: sl/' /tmp/changed; codesign -v /tmp/changed; echo "good $a, changed $?"; launchctl list | head -12
G
for t in live-t1 small-t1; do BOOT_ARGS="serial=3 -v delay_above_gb=1 nbuf=1024 lq_nslots=2" boot $t ${t%%-*} | grep ROW | cut -c1-90; ask $t 'kill -USR1 1'
  for i in $(seq 40); do ask $t 'launchctl print system/com.github.uvm.agent > /dev/null 2>&1 && echo up' 5 | grep -q up && break; sleep 0.5; done; echo "$t: launchd answers at ask $i"
  ask $t "$(cat signing.sh)" 90; tr -d '\r' < "vm-$t/serial.log" | grep -a "BaseSystem\|not present\|panic\|exited" | cut -c1-200 | head -8; down $t; done
