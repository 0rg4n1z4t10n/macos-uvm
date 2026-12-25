# Full builds as a layer again: recovery's own boot disk, and a layer that stands in for /System/Library. If the VM falls silent, once more with the kernel's messages.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; [ -s ios/disk.map ] && export IOSDISK=ios/disk.map
down > /dev/null 2>&1; DEMAND=1 REST=1 "$T/mkmap.sh" rest cache jobs files 2>&1 | tail -1 | cut -c1-200; DEMAND=1 "$T/mkmap.sh" syslib syslib cache jobs files 2>&1 | tail -1 | cut -c1-200
export BOOT=rest SYSLIB=syslib; cp -c fresh.dmg work.dmg
if simvm; then
  g "mount | grep -E 'System/Library|uvmsyslib'; cat /var/run/uvm-layers/*; sysctl vm.shared_region_pivot; launchctl list | wc -l"
  g -t 600 "/usr/local/uvm/app.sh device"; savelogs 784; exit
fi
down; export BOOT_ARGS="serial=3 delay_above_gb=1 nbuf=2048 max_valid_dma_addr=512 -v"
once rest syslib/disk.map:ro xcode/disk.map:ro "$("$T/runtimedisk.sh"):ro" work.dmg
for c in 'mount | cut -c1-120' 'cat /var/run/uvm-disks.log /var/run/uvm-layers/*' 'ls /System/Library/dyld | head -4' 'ls -l /uvm; ps ax | head -30'; do echo "-- $c"; g -t 20 "$c" 2>&1; done
sudo cat vm/serial.log > log/784-serial.log; tail -c 5000 log/784-serial.log | cut -c1-220; sudo grep -v "bad offset\|msr" vm/vmm.err | tail -5; down
