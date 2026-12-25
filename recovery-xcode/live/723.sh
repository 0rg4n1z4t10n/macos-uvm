# The disk of a VM whose iPhone has started (718's, or a new one with all of iOS's services), unmounted cleanly: what later VMs start from. Then the VMM with readonly-disks.patch.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
if ! g -t 30 "grep -q Finished /tmp/bs.txt && tail -2 /tmp/bs.txt"; then
  down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; simvm || { savelogs 723; exit 1; }
  g 'rm -f /private/var/tmp/com.apple.CoreSimulator.SimDevice.*/disabled*.plist'
  g -t 1300 "WAIT=1000 /usr/local/uvm/simboot.sh" > log/boot723.txt; grep -E "^boot|where the time" -A45 log/boot723.txt | grep -v "^PNG\|Detected" | cut -c1-150
  g -t 600 "/usr/local/uvm/app.sh sim"
fi
g -t 100 "$S shutdown all; killall Simulator CoreSimulatorService 2> /dev/null; sleep 2; cd /; rm -rf /uvm/tmp/* /uvm/disabled.plist; sync; umount /Volumes/uvmdev || umount -f /Volumes/uvmdev; mount | grep -c uvmdev"
down; cp -c work.dmg warm.dmg; du -sm warm.dmg
grep -q VTBLK_F_RO "$VMM/hv/src/lib/pci_virtio_block.c" || { git -C "$VMM/.." apply "$X/readonly-disks.patch" && make -C "$VMM/hv" > make.log 2>&1 || tail make.log; }
