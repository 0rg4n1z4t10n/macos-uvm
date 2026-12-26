# The fewest launchd jobs with which a Developer ID signed program runs: start with those that were enough, take one out at a time.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" NETKEY=$KEY KCBOOT=1
cp "$(ls -d ~/actions-runner/cached/externals/node2*/bin/node | tail -1)" node-dev
cat > less.sh <<'S'
cd /Volumes/x
try() { rm -f node; cp n node; chmod 755 node; ./node --version > out.txt 2>&1; }
D=/System/Library/LaunchDaemons
until launchctl list 2> /dev/null | grep -q MobileFileIntegrity; do sleep 0.5; done; sleep 2
try && echo "all jobs: runs" || { echo "all jobs: $(cat out.txt)"; dmesg | grep -i amfi | tail -5; exit 1; }
for f in $D/*.plist; do
  case $f in *github.uvm*) continue ;; esac
  l=$(basename "$f" .plist); launchctl bootout system "$f" 2> /dev/null; sleep 0.3
  if try; then gone="$gone $l"; else
    echo "needed: $l | $(dmesg | grep -i "amfi" | tail -2 | tr '\n' ' ' | cut -c1-300)"; launchctl bootstrap system "$f"; sleep 1; try || echo "  and not back: $(cat out.txt)"
  fi
done
echo "not needed:$gone"; launchctl list; try && echo "still runs"
S
K='MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd|CodeSigningHelper|instlogd'
image less JOB="agent net dns" TRIM=1 BOOT_ARGS=serial=0 KEEP="$K"
uc exec -- /bin/sh -c 'mkdir -p /Volumes/x; mount_tmpfs -s 700000000 /Volumes/x'; uc put node-dev /Volumes/x/n; uc put less.sh /Volumes/x/less.sh
uc exec --timeout 10 -- /bin/kill -USR1 1; sleep 5; uc --wait 20 exec --timeout 200 -- /bin/sh /Volumes/x/less.sh
