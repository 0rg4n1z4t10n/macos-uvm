# Users have names on the host's files now (master.passwd made from passwd, base-spec.sh): does trustd stay, and does codesign -v get its answer? Two starts, no network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1; unset NET; export LIMIT=60; mkdir -p log
live() { "$H/hostbase.sh" live "$VMDIR"; }
small() { FILES=small "$H/hostbase.sh" live "$VMDIR"; }
cat > ask2.sh <<'G'
D=/System/Library/LaunchDaemons.uvm-disabled; id _trustd; id nobody; ls -l /etc/master.passwd; ls -ld /private/var/protected/trustd/private
for j in com.apple.trustd com.apple.MobileFileIntegrity com.apple.bsd.dirhelper; do cp $D/$j.plist /tmp/; chown 0:0 /tmp/$j.plist; chmod 644 /tmp/$j.plist; launchctl bootstrap system /tmp/$j.plist; echo "$j: $?"; done
codesign -v /bin/ls & p=$!; i=0; while kill -0 $p 2> /dev/null && [ $i -lt 60 ]; do i=$((i + 1)); sleep 0.5; done; kill $p 2> /dev/null; wait $p; echo "codesign -v: $?, $i halves of a second"
cp /bin/ls /tmp/changed; perl -0pi -e 's/usage: ls/usage: sl/' /tmp/changed; codesign -v /tmp/changed; echo "a changed copy: $?"; launchctl list; ps ax -o user,comm | grep "trustd\|amfid"
G
for t in live-u1 small-u1; do boot $t ${t%%-*} | grep ROW | cut -c1-60; guest $t 'kill -USR1 1; i=0; until launchctl list 2> /dev/null | grep -q uvm.agent || [ $i = 80 ]; do i=$((i + 1)); sleep 0.5; done; echo "launchd after $i halves of a second"' 2>&1 | tail -2
  python3 "$B/uvmctl.py" --vsock "vm-$t" exec --timeout 60 -- /bin/sh -c "$(cat ask2.sh)" 2>&1 | sed "s/^/$t: /" | cut -c1-200; down $t; done
