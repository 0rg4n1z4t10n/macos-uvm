# macOS 26 stopped starting since 24 Dec (117: no start, old or new VMM). On macos-26-intel with kernel messages on the serial line: today's
# defaults, then everything off (base with the library cache signed in one part), then each default alone on top of everything off. First the VMM
# of 24 Dec (f136f9f0, which started macOS 26 on this kind of Mac, 008.log of run 51604713045) with everything off: a fault of the host alone fails both.
# For a start that doesn't answer: uvm-start's and the VMM's messages and the end of the kernel's.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
sw_vers | tr '\n' ' '; echo
guard
"$B/get-basesystem.sh"
export NETKEY=$KEY NET=1 LIMIT=45
WARMLIST=0 "$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80; [ -f base/disk.img ] || { tail -20 mkbase.log; exit 1; }
CACHE_HASHES=code WARMLIST=0 "$B/mkbase.sh" base0 > mkbase0.log 2>&1; grep -a "made in" mkbase0.log | cut -c1-80; [ -f base0/disk.img ] || { tail -20 mkbase0.log; exit 1; }
for b in base base0; do VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/direct-boot.sh" $b/disk.img vm-prep-$b > prep-$b.log 2>&1 || tail -5 prep-$b.log; done
FAST="delay_above_gb=1 nbuf=1024 lq_nslots=2"
OFF=(UVM_VMM_KEXTS= UVM_VMM_LINKEDIT= UVM_VMM_LOWMEM= UVM_VMM_SET= UVM_VMM_FAST_IPI= UVM_VMM_READ_NOW= UVM_VMM_CLOCK_LATER= UVM_VMM_KEEP_KLD=
  UVM_VMM_FRESH_PANIC= UVM_VMM_WHOLE_NEST= UVM_VMM_PAGES_LATER= UVM_VMM_PAGES_PRIORITY= UVM_VMM_PAGE_CHUNK= FRESH_MEMORY=0 TRIM=0
  UVM_VMM_DROP_CLASSES=NoSuchClass UVM_VMM_CACHE_LATER=0 UVM_VMM_AMFI=1)
try() { # TAG BASE [VAR=VALUE]...
  local tag=$1 base=$2; shift 2
  guard
  ( for a in "$@"; do export "$a"; done; boot "$tag" "$B/uvm-start" $base/disk.img "vm-$tag" )
  if [ ! -s "vm-$tag/ready.json" ]; then
    echo "  start.log: $(tail -3 "vm-$tag/start.log" 2> /dev/null | tr '\n' ' ' | cut -c1-200)"
    grep -a "kcboot\|error\|abort\|exit" "vm-$tag/vmm.err" 2> /dev/null | grep -v "kexts left out\|kext list" | head -12 | sed 's/^/  vmm: /' | cut -c1-200
    grep -aE "panic|Panicked|UVM-PID1|launchd|Still waiting|BSD root|IOFindBSDRoot|AppleAPIC|mount" "vm-$tag/serial.log" 2> /dev/null | tail -12 | sed 's/^/  serial: /' | cut -c1-200
    echo "  serial lines: $(wc -l < "vm-$tag/serial.log" 2> /dev/null)"; tail -4 "vm-$tag/serial.log" 2> /dev/null | sed 's/^/  last: /' | cut -c1-200
  fi
  down "$tag"; sudo pkill -QUIT -f uvm-vmm-core 2> /dev/null; sleep 1
}
git -C "$W" fetch -q origin f136f9f0a74ef373aa6deeeb481b7cfb75fa3e09 && git -C "$W" worktree add -q "$OUT/old" f136f9f0a74ef373aa6deeeb481b7cfb75fa3e09 &&
  make -C "$OUT/old/vmm/hv" -j"$(sysctl -n hw.ncpu)" > make-old.log 2>&1 || { echo "the VMM of 24 Dec didn't build"; tail -5 make-old.log; }
try oldvmm base0 "${OFF[@]}" BOOT_ARGS=serial=3 VMM_CORE="$OUT/old/vmm/hv/build/uvm-vmm-core"
try today base BOOT_ARGS="serial=3 $FAST"
try off base0 "${OFF[@]}" BOOT_ARGS=serial=3
try cache2 base "${OFF[@]}" BOOT_ARGS=serial=3 UVM_VMM_CACHE_LATER=1
try args base0 "${OFF[@]}" BOOT_ARGS="serial=3 $FAST"
try amfi base0 "${OFF[@]}" BOOT_ARGS=serial=3 UVM_VMM_AMFI=
n=0
for one in UVM_VMM_KEXTS=$W/vmm/kernel/sets/product.txt UVM_VMM_LINKEDIT=0 UVM_VMM_LOWMEM=512 UVM_VMM_SET=vm_page_bucket_count=131072,preheat_min_bytes=32768:262144 \
  UVM_VMM_FAST_IPI=1 UVM_VMM_READ_NOW=128 UVM_VMM_CLOCK_LATER=1 UVM_VMM_KEEP_KLD=1 UVM_VMM_FRESH_PANIC=1 UVM_VMM_WHOLE_NEST=1 UVM_VMM_PAGES_LATER=5000 \
  UVM_VMM_PAGE_CHUNK=1 FRESH_MEMORY=1 TRIM=1 UVM_VMM_DROP_CLASSES=IOUSB*,IOHIDInterface,IOBluetooth*,AppleHSBluetooth*,IOThunderbolt*; do
  n=$((n + 1)); echo "ONE $n: $one"
  try one$n base0 "${OFF[@]}" BOOT_ARGS=serial=3 "$one"
done
