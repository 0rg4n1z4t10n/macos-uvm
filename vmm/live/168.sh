# The first name lookup, taken apart: the libraries it loads, what of them is in memory before and after, a kernel trace of it, then five starts each, in turns, without and with a lookup by our own service beforehand (look, now of a name that isn't cut short).
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 UVM_VMM_PAGES_LATER=60000 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
export WARM=$W/vmm/guest/warm/24H241.txt; plutil -extract ProductBuildVersion raw /System/Library/CoreServices/SystemVersion.plist
mounted hfsimage hfsall; export HFS=hfsall
eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
vm() { local t=$1; shift; sudo python3 "$B/uvmctl.py" --vsock "vm-$t" "$@"; }
t=hfs-libs-1; BOOT_ARGS="$KCARGS" one $t | grep ROW | cut -c1-100
vm $t put "$W/vmm/guest/build/resident" /tmp/resident; guest $t 'chmod 755 /tmp/resident; D=/System/Library/dyld/dyld_shared_cache_x86_64; L=/usr/local/uvm/lookup; /tmp/resident -l $D $D.01 > /tmp/b
DYLD_PRINT_LIBRARIES=1 $L -t github.com > /tmp/a 2>&1; /tmp/resident -l $D $D.01 > /tmp/c; for i in 1 2 3; do $L -t github.com | grep lookup; done; cat /tmp/a' > log/libs.txt 2> log/libs-memory.txt
cat log/libs-memory.txt; awk '/^started/ {after = 1; next} /^lookup/ {after = 2; print} {n[after + 0]++} END {print n[0], "libraries before main,", n[1], "at the first lookup,", n[2], "after"}' log/libs.txt; awk '/^started/ {on = 1} on' log/libs.txt | sed 's/.*> //' | cut -c1-110 | head -40
guest $t 'cat /tmp/b' > log/memory-before.txt; guest $t 'cat /tmp/c' > log/memory-after.txt; down $t
t=hfs-trace-1; BOOT_ARGS="$KCARGS trace=600000 trace_typefilter=C3,C4,C1f,S0130,C1" one $t | grep ROW | cut -c1-100; net $t
vm $t put "$W/vmm/guest/build/ktrace" /tmp/ktrace; guest $t 'chmod 755 /tmp/ktrace; /tmp/ktrace' > trace-net.txt; wc -l trace-net.txt; xz -T0 -c trace-net.txt > log/trace-net.txt.xz || gzip -c trace-net.txt > log/trace-net.txt.gz; down $t
for r in 1 2 3 4 5; do
  if ((r % 2)); then o="plain look2"; else o="look2 plain"; fi
  for v in $o; do
    a=""; [ $v = look2 ] && a=uvm.look=1
    BOOT_ARGS="$KCARGS $a" one hfs-$v-$r | grep ROW; net hfs-$v-$r; down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done
done > log/168-boots.txt; grep NET log/168-boots.txt
