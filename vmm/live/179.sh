# After the hand-over to launchd with a layer that brings a service, nobody listens in the guest (174, start 1): what became of the agent, asked by a command that runs across it.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1" DISKS=layer.dmg HFS=hfsjobs LIMIT=40
[ -f hfsjobs/disk.img ] && [ -f layer.dmg ] || { echo "174's images are gone"; exit 1; }
BOOT_ARGS="$KCARGS uvm.layers=1" one hfs-svc1 | cut -c1-60
sudo python3 "$B/uvmctl.py" --vsock vm-hfs-svc1 exec --timeout 60 -- /bin/sh -c 'cat /Volumes/layer1/jobs/*.plist; (sleep 1; kill -USR1 1) & for i in 3 4 8; do sleep $i; echo "== $i s more"; ps axo pid,ppid,etime,command | grep -E "uvm|launchctl|sbin/launchd"; done
  launchctl print system/com.github.uvm.agent | grep -E "state|runs|exit|reason|signal|pid"; cat /private/var/tmp/job; ls -la /var/run/uvm-layers /var/run/uvm-layers/services; ls /Library/Logs/DiagnosticReports /private/var/root/Library/Logs/DiagnosticReports; dmesg | tail -15
  echo "== by hand"; perl -e "alarm 6; exec \@ARGV" /usr/local/uvm/uvm-init agent --no-vsock --unix /tmp/x.sock --layer-services; echo "status $?"; cat /private/var/tmp/job; launchctl print system/com.github.uvm.test | head -12' 2>&1 | cut -c1-240
down hfs-svc1
