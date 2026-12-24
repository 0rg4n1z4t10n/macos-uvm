# The disk as an SSD (XNU then reads 16 to 128 KB around a page it needs, not 32 KB to 1 MB) against a turning one, dyld without libignition, and reading ahead with the shorter list that gives.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
down; hv=$GITHUB_WORKSPACE/vmm/hv/build; cp "$hv/uvm-vmm-core" "$hv/uvm-vmm-core-turning"
make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 2>&1 | grep -E "error:|warning:"; make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -i -E "error:|warning:"
export UNCOMPRESS=System/Library/dyld; : > empty.txt
FILES="/System/Library/dyld/dyld_shared_cache_x86_64 /System/Library/dyld/dyld_shared_cache_x86_64.01 /usr/lib/dyld /usr/local/uvm/uvm-init /usr/local/uvm/uvm-net /usr/local/uvm/lookup /usr/bin/true /bin/sh /bin/bash"
image base WARM=$OUT/empty.txt OC_FLAGS="--own-net-entitlement $KEY"
web base ssd-1; uc exec -- /usr/local/uvm/resident -l $FILES > warm-ssd.txt; uc exec -- /usr/sbin/ioreg -rc IOAHCIBlockStorageDevice -d1 -l | grep -i "medium type"
web base turning-1 VMM_CORE=$hv/uvm-vmm-core-turning; uc exec -- /usr/local/uvm/resident $FILES
web base noign-1 BOOT_ARGS="serial=0 dyld_flags=0x8"
awk 'NF == 2 {n += $2} END {print n / 1024 " MB to read ahead"}' warm-ssd.txt; cp warm-ssd.txt log/
image near WARM=$OUT/warm-ssd.txt OC_FLAGS="--own-net-entitlement $KEY"
web near near-1; web near near-noign BOOT_ARGS="serial=0 dyld_flags=0x8"
