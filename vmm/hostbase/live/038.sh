# On the host's files trustd ends with 78 ("the job's settings don't fit") once launchd runs, on recovery's it stays. Which setting? Two starts, no network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1; [ -s rec/disk.img ] || "$B/mkbase.sh" rec > mkbase.log 2>&1 || { tail -20 mkbase.log; exit 1; }
unset NET; export LIMIT=60; mkdir -p log
live() { "$H/hostbase.sh" live "$VMDIR"; }
rec() { "$B/direct-boot.sh" rec/disk.img "$VMDIR"; }
cat > ask.sh <<'G'
D=/System/Library/LaunchDaemons.uvm-disabled
one() { cp $D/$1.plist /tmp/$1.plist; chown 0:0 /tmp/$1.plist; chmod 644 /tmp/$1.plist; }
state() { launchctl print system/$1 2>&1 | grep -E "^	(state|username|group|runs|last exit|pid|program|spawn type|path) |reason|EX_|error"; }
one com.apple.trustd; plutil -convert xml1 -o - /tmp/com.apple.trustd.plist | grep '^	<key>' | tr -d '\n\t'; echo
for k in UserName GroupName HomeDirectory WorkingDirectory SandboxProfile Program; do echo "$k: $(plutil -extract $k raw /tmp/com.apple.trustd.plist 2>&1 | tail -1)"; done
id _trustd; grep -c . /etc/master.passwd; grep "^_trustd" /etc/passwd /etc/group; ls -lde /private/var/protected /private/var/protected/trustd /private/var/protected/trustd/private /private/var/db/trustd /private/var/empty 2>&1; mount | cut -c1-90
launchctl bootstrap system /tmp/com.apple.trustd.plist; launchctl kickstart system/com.apple.trustd; sleep 2; echo "== as it is"; state com.apple.trustd; launchctl error 78 2>&1 | head -2
launchctl bootout system/com.apple.trustd; sleep 1
for k in "UserName GroupName" SandboxProfile "UserName GroupName SandboxProfile HomeDirectory WorkingDirectory"; do one com.apple.trustd; for n in $k; do plutil -remove $n /tmp/com.apple.trustd.plist > /dev/null 2>&1; done
  launchctl bootstrap system /tmp/com.apple.trustd.plist; launchctl kickstart system/com.apple.trustd; sleep 2; echo "== without $k"; state com.apple.trustd; launchctl bootout system/com.apple.trustd; sleep 1; done
mkdir -p /private/var/protected/trustd; chown -R _trustd:_trustd /private/var/protected/trustd; one com.apple.trustd; launchctl bootstrap system /tmp/com.apple.trustd.plist; launchctl kickstart system/com.apple.trustd; sleep 2; echo "== with its folder"; state com.apple.trustd
for j in com.apple.MobileFileIntegrity com.apple.bsd.dirhelper; do one $j; launchctl bootstrap system /tmp/$j.plist; done; codesign -v /bin/ls & p=$!; sleep 15; kill $p 2> /dev/null; wait $p; echo "codesign -v: $?"
/usr/libexec/trustd > /tmp/t 2>&1 & p=$!; sleep 3; kill $p; wait $p; echo "by hand: $?"; head -5 /tmp/t
G
for t in live-t1 rec-t1; do boot $t ${t%%-*} | grep ROW | cut -c1-60; guest $t 'kill -USR1 1; sleep 10; until launchctl print system > /tmp/s 2>&1 && grep -q com.github.uvm.agent /tmp/s; do sleep 0.5; done; echo over' 2>&1 | tail -2
  python3 "$B/uvmctl.py" --vsock "vm-$t" exec --timeout 120 -- /bin/sh -c "$(cat ask.sh)" 2>&1 | sed "s/^/$t: /" | cut -c1-200; tr -d '\r' < "vm-$t/serial.log" | grep -a trustd | head -5; down $t; done
