# Direct boot: reading ahead (uvm-start) with the list that a boot from an SSD gives, against the same without reading ahead.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS=System/Library/dyld NETKEY=$KEY KCBOOT=1
image near WARM=$OUT/warm-ssd.txt BOOT_ARGS=serial=0
web near near-1; web base ssd-3; web near near-2; web near near-noign BOOT_ARGS="serial=0 dyld_flags=0x8"
