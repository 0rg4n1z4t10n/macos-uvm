# With a program under the name that launchd starts for the Data volume (base-spec.sh; 045 showed that a whole macOS has none), are recovery's folders there after the
# takeover, and do trustd and codesign -v still work? Two starts, no network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1; unset NET; export LIMIT=60 BOOT_ARGS="serial=3 -v delay_above_gb=1 nbuf=1024 lq_nslots=2"; mkdir -p log
live() { "$H/hostbase.sh" live "$VMDIR"; }
small() { FILES=small "$H/hostbase.sh" live "$VMDIR"; }
cat > ask3.sh <<'G'
i=0; until launchctl list 2> /dev/null | grep -q uvm.agent || [ $i = 80 ]; do i=$((i + 1)); sleep 0.5; done; echo "launchd after $i halves of a second"
ls -ld /private/var/protected/trustd/private /System/Volumes/Data/Library/Keychains /private/var/root/Library/Keychains /private/var/db/mds
D=/System/Library/LaunchDaemons.uvm-disabled; id _trustd
for j in com.apple.trustd com.apple.securityd com.apple.MobileFileIntegrity; do cp $D/$j.plist /tmp/ 2> /dev/null || continue; chown 0:0 /tmp/$j.plist; chmod 644 /tmp/$j.plist; launchctl bootstrap system /tmp/$j.plist; echo "$j: $?"; done
codesign -v /bin/ls; echo "codesign -v: $?"; cp /bin/ls /tmp/changed; perl -0pi -e 's/usage: ls/usage: sl/' /tmp/changed; codesign -v /tmp/changed; echo "a changed copy: $?"
security list-keychains; launchctl list
G
for t in live-f1 small-f1; do boot $t ${t%%-*} | grep ROW | cut -c1-60; guest $t 'kill -USR1 1' 2>&1 | tail -2
  python3 "$B/uvmctl.py" --vsock "vm-$t" exec --timeout 90 -- /bin/sh -c "$(cat ask3.sh)" 2>&1 | sed "s/^/$t: /" | cut -c1-200
  tr -d '\r' < "vm-$t/serial.log" | grep -a "launchd|" | grep "restore-data\|not present" | cut -c1-200; down $t; done
