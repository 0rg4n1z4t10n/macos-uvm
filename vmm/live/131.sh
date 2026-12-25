# Direct boot: the library cache with a signature of 4 MB in place of 7 (resign.py), and reading ahead with the list of an SSD boot, against neither.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS=System/Library/dyld NETKEY=$KEY KCBOOT=1
image small RESIGN=1 WARM=$OUT/empty.txt BOOT_ARGS=serial=3; grep -a "resign\|dyld_shared_cache" vm/vm-up.out | cut -c1-600; grep -a -i "shared_cache\|shared region\|signature" vm/serial.log | cut -c1-200 | head
[ -s vm/ready.json ] && { web small small-1; web base ssd-3; web small small-2; }
image near WARM=$OUT/warm-ssd.txt BOOT_ARGS=serial=0
web near near-1; web near near-2
