# Why the VM falls silent once a layer stands in for /System/Library: kernel messages on, then one command after another.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; export BOOT_ARGS="serial=3 delay_above_gb=1 nbuf=2048 max_valid_dma_addr=512 -v"
once rest syslib/disk.map:ro xcode/disk.map:ro "$("$T/runtimedisk.sh"):ro" work.dmg
for c in 'mount | cut -c1-120' 'cat /var/run/uvm-disks.log /var/run/uvm-layers/*' 'ls /System/Library/dyld | head -4' 'ls -l /uvm; ps ax | head -30'; do echo "-- $c"; g -t 20 "$c" 2>&1; done
sudo tail -c 5000 vm/serial.log | cut -c1-220; sudo cp vm/serial.log log/719-serial.log; sudo chown "$(id -u)" log/719-serial.log; sudo tail -5 vm/vmm.err; down
