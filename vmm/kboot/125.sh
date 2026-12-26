# Why macOS 26 takes 7 s and more to the first command on a macos-26-intel Mac (123), against about 2 to 3 s for macOS 15 on macos-15-intel:
# this Mac's speed (hostspeed), and three starts each on a base without a read-ahead list (none exists for macOS 26 yet) and on one made
# with a new list, with the kernel's stages (UVM_VMM_WATCH, kernel/steps.py). The new list is printed, for vmm/guest/warm/.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
cc -O2 -o hostspeed "$W/vmm/tools/hostspeed.c" || exit 1
sw_vers | tr '\n' ' '; sysctl -n machdep.cpu.brand_string hw.ncpu hw.memsize | tr '\n' ' '; echo
guard
"$B/get-basesystem.sh"
export NETKEY=$KEY NET=1 LIMIT=60
build_id=$(ls "$W"/vmm/guest/warm/ | tr '\n' ' '); echo "warm lists before: $build_id"
WARMLIST=0 "$B/mkbase.sh" base0 > mkbase0.log 2>&1; grep -a "made in" mkbase0.log | cut -c1-80; [ -f base0/disk.img ] || { tail -20 mkbase0.log; exit 1; }
"$B/mkbase.sh" basew > mkbasew.log 2>&1; grep -a "made in\|warm\|list" mkbasew.log | cut -c1-120; [ -f basew/disk.img ] || { tail -20 mkbasew.log; exit 1; }
for f in "$W"/vmm/guest/warm/*.txt; do case " $build_id " in *" $(basename "$f") "*) ;; *) echo "NEW LIST $(basename "$f"), $(wc -l < "$f") lines"; sed 's/^/WARM /' "$f";; esac; done
for b in base0 basew; do VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/direct-boot.sh" $b/disk.img vm-prep-$b > /dev/null 2>&1; done
export UVM_VMM_WATCH=pmap_initialized,gIOCatalogue,kernelcache_uuid_valid,real_ncpus,kernproc,nbuf_headers,rootdev,rootvp,rootvnode
for r in 1 2 3; do
  if ((r % 2)); then pair="base0 basew"; else pair="basew base0"; fi
  for b in $pair; do
    k=$b-$r; guard
    echo "HOST $k $(./hostspeed)"
    boot "$k" "$B/uvm-start" $b/disk.img "vm-$k"
    steps "$k"
    down "$k"
  done
done
python3 "$W/vmm/kernel/steps.py" log base0 basew < log/rows.txt
