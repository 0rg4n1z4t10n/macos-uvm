# A Developer ID signed program that hangs with only amfid and trustd: who waits, from outside, before and after more jobs are added.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" NETKEY=$KEY KCBOOT=1
[ -f node-dev ] || cp "$(ls -d ~/actions-runner/cached/externals/node2*/bin/node | tail -1)" node-dev
V='JOB=agent net dns'; K='KEEP=MobileFileIntegrity|trustd'
if [ -f rec-least.cdr ]; then boot least hang BOOT_ARGS=serial=3; else image least "$V" TRIM=1 BOOT_ARGS=serial=3 "$K"; fi
uc exec -- /bin/sh -c 'mkdir -p /Volumes/x; mount_tmpfs -s 900000000 /Volumes/x'; uc put node-dev /Volumes/x/n; uc exec -- /bin/chmod 755 /Volumes/x/n
uc exec --timeout 10 -- /bin/kill -USR1 1; sleep 8; lines=$(wc -l < vm/serial.log)
g() { perl -e 'alarm shift; exec @ARGV' 12 sudo python3 "$B/uvmctl.py" --vsock vm exec --timeout 10 -- /bin/sh -c "$1" 2>&1; }
(python3 -c 'import time; print("start %.1f" % time.time())'; uc exec --timeout 150 -- /Volumes/x/n --version; python3 -c 'import time; print("end %.1f" % time.time())') > node.txt 2>&1 & w=$!
look() { echo "== $1"; g 'ps axo pid,ppid,stat,wchan,etime,command'; g 'launchctl print system/com.apple.trustd | grep -E "state|pid|runs|exit|active" | head; launchctl print system/com.apple.MobileFileIntegrity | grep -E "state|pid|runs" | head -4'; tail -n +"$((lines + 1))" vm/serial.log | grep -a -vE "bad offset|com.github" | cut -c1-210 | tail -25; lines=$(wc -l < vm/serial.log); echo "node: $(tr '\n' ' ' < node.txt)"; }
sleep 8; look "8 s after its start"
for j in configd notifyd logd securityd; do g "launchctl bootstrap system /System/Library/LaunchDaemons.uvm-disabled/com.apple.$j.plist"; sleep 6; look "+ $j"; done
kill $w 2> /dev/null; down
