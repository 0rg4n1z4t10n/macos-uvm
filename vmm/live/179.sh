# After the hand-over to launchd with a layer that brings a service, nobody listens in the guest (174, start 1): what became of the agent, asked by a command that runs across it.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; declare -F mounted > /dev/null || eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd'
withjobs() { sudo env KEEP="$K" "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; wc -l jobs.spec; EXTRA=$PWD/jobs.spec hfsimage hfsjobs; }
[ -f hfsjobs/disk.img ] || mounted withjobs
[ -f layer.dmg ] || hdiutil create -quiet -size 64m -fs HFS+ -volname layer1 -layout GPTSPUD layer.dmg
d=$(hdiutil attach -nobrowse layer.dmg | awk '/layer1/ {print $1}'); mkdir -p /Volumes/layer1/bin /Volumes/layer1/jobs; printf '#!/bin/sh\necho tool of the layer\n' > /Volumes/layer1/bin/uvmtool; chmod 755 /Volumes/layer1/bin/uvmtool
echo '{"path": ["bin"], "services": ["jobs/com.github.uvm.test.plist"]}' > /Volumes/layer1/uvm-layer.json
plutil -create xml1 /Volumes/layer1/jobs/com.github.uvm.test.plist && plutil -insert Label -string com.github.uvm.test /Volumes/layer1/jobs/com.github.uvm.test.plist && plutil -insert ProgramArguments -json '["/bin/sh","-c","id > /private/var/tmp/job; date >> /private/var/tmp/job"]' /Volumes/layer1/jobs/com.github.uvm.test.plist && plutil -insert RunAtLoad -bool true /Volumes/layer1/jobs/com.github.uvm.test.plist; ls -lR /Volumes/layer1 | head -20; hdiutil detach "$d"
[ -f data.dmg ] || hdiutil create -quiet -size 256m -fs APFS -volname data -layout GPTSPUD data.dmg
export DISKS=layer.dmg HFS=hfsjobs LIMIT=40
BOOT_ARGS="$KCARGS uvm.layers=1" one hfs-svc1 | cut -c1-60
sudo python3 "$B/uvmctl.py" --vsock vm-hfs-svc1 exec --timeout 60 -- /bin/sh -c 'cat /Volumes/layer1/jobs/*.plist; (sleep 1; kill -USR1 1) & for i in 3 4 8; do sleep $i; echo "== $i s more"; ps axo pid,ppid,etime,command | grep -E "uvm|launchctl|sbin/launchd"; done
  launchctl print system/com.github.uvm.agent | grep -E "state|runs|exit|reason|signal|pid"; cat /private/var/tmp/job; ls -la /var/run/uvm-layers /var/run/uvm-layers/services; ls /Library/Logs/DiagnosticReports /private/var/root/Library/Logs/DiagnosticReports; dmesg | tail -15
  echo "== by hand"; perl -e "alarm 6; exec \@ARGV" /usr/local/uvm/uvm-init agent --no-vsock --unix /tmp/x.sock --layer-services; echo "status $?"; cat /private/var/tmp/job; launchctl print system/com.github.uvm.test | head -12' 2>&1 | cut -c1-240
down hfs-svc1
