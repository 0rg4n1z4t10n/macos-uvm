# macOS 26 lets nobody signal process 1 (051): the hand-over to Apple's launchd by uvm-init launchd, on the host's files, on their small part and on recovery's, with codesign -v and
# the three services it needs. Three starts, no network. Everything after the takeover is asked by new commands.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; beacon; build || exit 1; unset NET; export LIMIT=60; mkdir -p log
[ -f rec-later/disk.img ] || CACHE_HASHES=later "$B/mkbase.sh" rec-later > mkbase.log 2>&1
live() { "$H/hostbase.sh" live "$VMDIR"; }
small() { FILES=small "$H/hostbase.sh" live "$VMDIR"; }
rec() { "$B/direct-boot.sh" rec-later/disk.img "$VMDIR"; }
ask() { python3 "$B/uvmctl.py" --vsock "vm-$1" exec --timeout "${3:-40}" -- /bin/sh -c "$2" 2>&1 | sed "s/^/$1: /" | cut -c1-200; }
cat > signing.sh <<'G'
D=/System/Library/LaunchDaemons.uvm-disabled; id _trustd; ls -ld /private/var/protected/trustd/private /System/Volumes/Data/Library/Keychains
for j in com.apple.trustd com.apple.MobileFileIntegrity com.apple.bsd.dirhelper; do cp $D/$j.plist /tmp/ || continue; chown 0:0 /tmp/$j.plist; chmod 644 /tmp/$j.plist; launchctl bootstrap system /tmp/$j.plist; echo "$j: $?"; done
codesign -v /bin/ls; a=$?; cp /bin/ls /tmp/changed; perl -0pi -e 's/usage: ls/usage: sl/' /tmp/changed; codesign -v /tmp/changed; echo "good $a, changed $?"; launchctl list | head -12
G
for t in live-t2 small-t2 rec-t2; do BOOT_ARGS="serial=3 -v delay_above_gb=1 nbuf=1024 lq_nslots=2" boot $t ${t%%-*} | grep ROW | cut -c1-90; ask $t '/usr/local/uvm/uvm-init launchd; echo asked: $?'
  for i in $(seq 40); do ask $t 'launchctl print system/com.github.uvm.agent > /dev/null 2>&1 && echo up' 5 | grep -q up && break; sleep 0.5; done; echo "$t: launchd answers at ask $i"
  ask $t "$(cat signing.sh)" 90; tr -d '\r' < "vm-$t/serial.log" | grep -a "BaseSystem\|not present\|panic\|exited" | cut -c1-200 | head -8; down $t; done
# The first beacon's lists showed the start of its job's token in git's command line.
o=vmm-logs/51794149465-beacon; cd "$W" && git fetch -q origin "$o" && git show FETCH_HEAD:beacon.txt | sed 's/x-access-token:[^ ]*/(token)/' > "$OUT/old.txt" && b=$(git hash-object -w "$OUT/old.txt") &&
  c=$(git -c user.name=uvm-ci -c user.email=uvm-ci@users.noreply.github.com commit-tree -m "without the token's start" "$(printf '100644 blob %s\tbeacon.txt\n' "$b" | git mktree)") && git push -qf origin "$c:refs/heads/$o" && echo "old beacon tidied"
