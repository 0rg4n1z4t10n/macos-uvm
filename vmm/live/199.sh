# trustd gives up without dirhelper and opendirectoryd (live 198): does GitHub's own Node start once they are there, with which of them, and how fast?
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" NETKEY=$KEY KCBOOT=1
[ -f node-dev ] || cp "$(ls -d ~/actions-runner/cached/externals/node2*/bin/node | tail -1)" node-dev
V='JOB=agent net dns'; K='KEEP=MobileFileIntegrity|trustd'
if [ -f rec-least.cdr ]; then boot least hang BOOT_ARGS=serial=3; else image least "$V" TRIM=1 BOOT_ARGS=serial=3 "$K"; fi
uc exec -- /bin/sh -c 'mkdir -p /Volumes/x; mount_tmpfs -s 900000000 /Volumes/x'; uc put node-dev /Volumes/x/n; uc exec -- /bin/chmod 755 /Volumes/x/n
uc exec --timeout 10 -- /bin/kill -USR1 1; sleep 8; lines=$(wc -l < vm/serial.log)
g() { perl -e 'alarm shift; exec @ARGV' 12 sudo python3 "$B/uvmctl.py" --vsock vm exec --timeout 10 -- /bin/sh -c "$1" 2>&1; }
node() { g 'cd /; { time -p perl -e "alarm 10; exec @ARGV" /Volumes/x/n --version; } 2>&1 | tr "\n" " "; echo; launchctl print system/com.apple.trustd | grep -E "state =|pid|runs|exit code" | tr "\n\t" "  "; echo'; }
boot_job() { g "launchctl bootstrap system /System/Library/LaunchDaemons.uvm-disabled/$1.plist"; }
g 'ls /System/Library/LaunchDaemons.uvm-disabled | grep -E "dirhelper|opendirectory"'
boot_job com.apple.bsd.dirhelper; for i in 1 2; do sleep 11; echo "== + dirhelper $i"; node; done
boot_job com.apple.opendirectoryd; for i in 1 2 3; do sleep 11; echo "== + opendirectoryd $i"; node; done
g 'ps axo pid,rss,comm | grep -vE "sh$|ps$|grep"'
tail -n +"$((lines + 1))" vm/serial.log | grep -a "requestor = " | sed -E 's/.*failed lookup: name = ([^,]*).*requestor = ([a-zA-Z.]*).*/\1 by \2/' | sort | uniq -c | sort -rn | head -30
down
