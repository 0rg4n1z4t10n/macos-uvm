# A base that has the journal from the beginning against one that gets it at the first write: starts and the first "writable". With 059 that is 12 starts, all that one Mac gets.
#starts 8
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; none_runs; w=/usr/local/uvm/uvm-init
[ -f base2/boot-uuid ] || { rm -rf base2; JOURNAL=1 WARMLIST=0 "$B/mkbase.sh" base2 > mkbase2.log 2>&1; [ -f base2/boot-uuid ] || { tail -20 mkbase2.log; exit 1; }
  VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/direct-boot.sh" base2/disk.img vm-prep2 > /dev/null 2>&1; }
for i in 1 2 3 4; do for b in base base2; do k=bc-$b; rm -rf vm-$k; boot $k "$B/uvm-start" $b/disk.img vm-$k | grep ROW | cut -c1-240
  guest $k "[ $i != 1 ] || mount | head -1; time $w writable /usr/local/n; mount | head -1; $w writable /usr/local/m" 2>&1 | grep -v "user\|sys\|^$" | tr '\n' ' '; echo
  "$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs; done; done
