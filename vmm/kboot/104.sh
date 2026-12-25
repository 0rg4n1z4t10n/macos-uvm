# The READY count with the roles swapped (kboot: without, kboot2: with). In 102 both Macs were lost after their 15th start, one with
# UVM_VMM_READY and one without; the halt from inside the guest never ended a VM there, so each start now ends with the VMM's power off.
# After each start: free, wired and compressed memory, swap, free disk and leftover processes, to see whether anything adds up.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
cc -O2 -o hostspeed "$W/vmm/tools/hostspeed.c" || exit 1
guard
"$B/get-basesystem.sh"
"$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80
export NETKEY=$KEY NET=1
VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/direct-boot.sh" base/disk.img vm-prep > /dev/null 2>&1
ready=1; [ "${LIVE_NAME:-kboot}" = kboot2 ] && ready=
if [ -n "$ready" ]; then ready=; else ready=1; fi
export UVM_VMM_READY=$ready
echo "ROLE ${LIVE_NAME:-kboot} UVM_VMM_READY=${ready:-off} on $(sysctl -n machdep.cpu.brand_string)" | tee -a log/rows.txt
for n in $(seq 40); do
  k=s$n
  guard
  free=$(vm_stat | awk '/page size/ {p = $8} /Pages free/ {f = $3} END {printf "%d", f * p / 2^20}')
  echo "HOST $k $(./hostspeed) free $free MB" >> log/rows.txt
  boot "$k" "$B/uvm-start" base/disk.img "vm-$k" > /dev/null
  row=$(grep "^ROW $k " log/rows.txt | tail -1 | awk '{print $3, $4, $5}')
  used=$(grep -ac "kernel is ready from an earlier start" "vm-$k/vmm.err")
  how=poweroff; down "$k"
  for _ in $(seq 100); do pgrep -x uvm-vmm-core > /dev/null || break; sleep 0.1; done
  echo "START $n ready=${ready:-off} file-used=$used times $row $(grep "^HOST $k " log/rows.txt | cut -d' ' -f3-) stop $how" | tee -a log/rows.txt
  rm -rf "vm-$k"
  vm_stat | awk -v n=$n -v left="$(pgrep -lf 'uvm-vmm-core|uvm-start|uvmctl' | wc -l | tr -d ' ')" -v swap="$(sysctl -n vm.swapusage | awk '{print $6}')" -v disk="$(df -m . | awk 'NR == 2 {print $4}')" \
    '/page size/ {p = $8} /Pages free/ {f = $3} /Pages wired/ {w = $4} /occupied by compressor/ {c = $5} /File-backed/ {fb = $3}
     END {printf "AFTER %d free %d wired %d compressed %d files %d MB, swap used %s, disk free %s MB, leftover processes %s\n", n, f * p / 2^20, w * p / 2^20, c * p / 2^20, fb * p / 2^20, swap, disk, left}' | tee -a log/rows.txt
done
echo "DONE 40 starts with UVM_VMM_READY=${ready:-off}" | tee -a log/rows.txt
