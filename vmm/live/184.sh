# Four switches to launchd in turns, without and with a layer that brings a service: whether the agent answers from outside afterwards, and what it logged.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; declare -F mounted > /dev/null || eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd'
withjobs() { sudo env KEEP="$K" "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; wc -l jobs.spec; EXTRA=$PWD/jobs.spec hfsimage hfsjobs; }
rm -rf hfsjobs; mounted withjobs
[ -f layer.dmg ] || hdiutil create -quiet -size 64m -fs HFS+ -volname layer1 -layout GPTSPUD layer.dmg
d=$(hdiutil attach -nobrowse layer.dmg | awk '/layer1/ {print $1}'); mkdir -p /Volumes/layer1/bin /Volumes/layer1/jobs; printf '#!/bin/sh\necho tool of the layer\n' > /Volumes/layer1/bin/uvmtool; chmod 755 /Volumes/layer1/bin/uvmtool
echo '{"path": ["bin"], "services": ["jobs/com.github.uvm.test.plist"]}' > /Volumes/layer1/uvm-layer.json
plutil -create xml1 /Volumes/layer1/jobs/com.github.uvm.test.plist && plutil -insert Label -string com.github.uvm.test /Volumes/layer1/jobs/com.github.uvm.test.plist && plutil -insert ProgramArguments -json '["/bin/sh","-c","id > /private/var/tmp/job; date >> /private/var/tmp/job"]' /Volumes/layer1/jobs/com.github.uvm.test.plist && plutil -insert RunAtLoad -bool true /Volumes/layer1/jobs/com.github.uvm.test.plist; ls -lR /Volumes/layer1 | head -20; hdiutil detach "$d"
[ -f data.dmg ] || hdiutil create -quiet -size 256m -fs APFS -volname data -layout GPTSPUD data.dmg
export HFS=hfsjobs LIMIT=40; vm() { perl -e 'alarm shift; exec @ARGV' 15 sudo python3 "$B/uvmctl.py" --vsock vm-$t exec --timeout 10 -- "$@" 2>&1; }
for r in 1 2 3 4; do
  t=hfs-switch$r; a=""; export DISKS=data.dmg; [ $((r % 2)) = 1 ] || { DISKS=layer.dmg a=uvm.layers=1; }
  BOOT_ARGS="$KCARGS $a" one $t | cut -c1-60
  (sudo python3 "$B/uvmctl.py" --vsock vm-$t exec --timeout 60 -- /bin/sh -c 'sleep 3; netstat -an -f vsock; sleep 9; echo "== inside, after 12 s"; netstat -an -f vsock; cat /private/var/log/uvm-agent.log; ps axo pid,ppid,etime,command | grep "[u]vm-init agent"' 2>&1 | cut -c1-200) & l=$!
  sleep 1; vm /bin/sh -c 'kill -USR1 1'; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14; do vm /bin/echo "answer $i" | tail -1; sleep 1; done | uniq -c -f 9; wait $l; vm /bin/sh -c 'echo last; cat /private/var/log/uvm-agent.log'; down $t
done
