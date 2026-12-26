# What amfid and trustd wait for when they are the only jobs: the services they ask launchd for, and the time with configd and others added.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" NETKEY=$KEY KCBOOT=1
[ -f node-dev ] || cp "$(ls -d ~/actions-runner/cached/externals/node2*/bin/node | tail -1)" node-dev
cat > wait.sh <<'S'
cd /Volumes/x; TIMEFORMAT=%R; O=/System/Library/LaunchDaemons.uvm-disabled; n=0
try() { n=$((n + 1)); cp n node$n; chmod 755 node$n; ./node$n --version > out$n.txt 2>&1 & p=$!; for i in $(seq 125); do kill -0 $p 2> /dev/null || break; sleep 0.2; done
  kill -0 $p 2> /dev/null && echo "waits more than $((i / 5)) s" || echo "$((i * 2)) tenths of a second: $(cat out$n.txt)"; rm -f node$((n - 1)); }
until launchctl list 2> /dev/null | grep -q "^[0-9].*MobileFileIntegrity"; do sleep 0.2; done
echo "alone: $(try)"
for j in "$@"; do launchctl bootstrap system $O/com.apple.$j.plist; sleep 1; echo "+ $j: $(try)"; done
launchctl list
S
image least JOB="agent net dns" TRIM=1 BOOT_ARGS=serial=3 KEEP='MobileFileIntegrity|trustd'
uc exec -- /bin/sh -c 'mkdir -p /Volumes/x; mount_tmpfs -s 900000000 /Volumes/x; ls /System/Library/LaunchDaemons.uvm-disabled | grep -iE "config|notif|secur|dns|network|sym"'; uc put node-dev /Volumes/x/n; uc put wait.sh /Volumes/x/wait.sh
uc exec --timeout 10 -- /bin/kill -USR1 1; uc --wait 20 exec --timeout 200 -- /bin/bash /Volumes/x/wait.sh configd notifyd securityd cfprefsd.xpc.daemon opendirectoryd
echo "== asked for in vain"; grep -a "failed lookup" vm/serial.log | sed -E 's/.*name = ([^,]*),.*requestor = ([^[]*)\[.*/\2 \1/' | sort | uniq -c | sort -rn | head -50
grep -a -iE "trustd|amfid" vm/serial.log | grep -v "failed lookup\|internal event\|service state" | tail -25 | cut -c1-220
