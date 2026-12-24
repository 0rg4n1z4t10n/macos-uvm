# The VMM's table routes interrupts for slots 1 to 8 only. Do three extra disks come up in slots 4 to 6?
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down; export LIMIT=40 MEM=4G; truncate -s 100m e1.img e2.img e3.img
up plain e1.img e2.img e3.img; g 'ls /dev/disk?; ioreg -w0 -c AppleVirtIOBlockStorageDevice | grep "AppleVirtIOBlockStorageDevice " | grep -c "!registered"'; down
