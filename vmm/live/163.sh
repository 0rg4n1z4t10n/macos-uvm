# A command that runs across the hand-over to launchd, with the listening socket passed on; then amfid with trustd only and with one more job each time.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" NETKEY=$KEY KCBOOT=1
[ -f node-dev ] || cp "$(ls -d ~/actions-runner/cached/externals/node2*/bin/node | tail -1)" node-dev
cat > more.sh <<'S'
cd /Volumes/x; TIMEFORMAT=%R; O=/System/Library/LaunchDaemons.uvm-disabled
say() { echo "$(sysctl -n kern.boottime | sed 's/.*sec = \([0-9]*\),.*/\1/' | xargs -I@ expr $(date +%s) - @) s: $*"; }
try() { rm -f node; cp n node; chmod 755 node; { time ./node --version > out.txt 2>&1; } 2> t.txt; echo "$(tail -1 t.txt) s $(cat out.txt)"; }
say "asked"; launchctl list > l.txt 2>&1; say "launchctl list answers: $(wc -l < l.txt)"
until launchctl list 2> /dev/null | grep -q "^[0-9].*MobileFileIntegrity"; do sleep 0.2; done; say "amfid runs"
say "first: $(try)"; say "second: $(try)"
for j in notifyd securityd cfprefsd.xpc.daemon opendirectoryd coreservicesd syslogd bsd.dirhelper UserEventAgent-System configd; do
  launchctl bootstrap system $O/com.apple.$j.plist; sleep 1; say "+ $j: $(try)"
done
launchctl list; dmesg | grep -iE "amfi|trustd" | tail -12
S
image least JOB="agent net dns" TRIM=1 BOOT_ARGS=serial=0 KEEP='MobileFileIntegrity|trustd'
uc exec -- /bin/sh -c 'mkdir -p /Volumes/x; mount_tmpfs -s 700000000 /Volumes/x'; uc put node-dev /Volumes/x/n; uc put more.sh /Volumes/x/more.sh
(uc exec --timeout 60 -- /bin/sh -c 'for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do echo $i; sleep 1; done; echo went on across it' | tail -1) & l=$!
(for i in $(seq 100); do uc exec --timeout 5 -- /usr/bin/true || echo "short command $i failed"; done; echo "100 short commands across it") & m=$!
sleep 2; uc exec --timeout 10 -- /bin/kill -USR1 1; wait $l $m; uc --wait 20 exec --timeout 240 -- /bin/bash /Volumes/x/more.sh
