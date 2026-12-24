# Direct boot: 131 again with the plain image that 130 couldn't make: plain, smaller signature, and reading ahead.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS=System/Library/dyld NETKEY=$KEY KCBOOT=1; : > empty.txt
image base WARM=$OUT/empty.txt BOOT_ARGS=serial=0
web base base-1; uc exec -- /usr/local/uvm/resident -l $FILES > warm-ssd.txt; awk 'NF == 2 {n += $2} END {print n / 1024 " MB to read ahead"}' warm-ssd.txt; cp warm-ssd.txt log/
web small small-3; web base base-2
image near WARM=$OUT/warm-ssd.txt BOOT_ARGS=serial=0
web near near-3
