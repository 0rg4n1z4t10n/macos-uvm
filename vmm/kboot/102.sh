# Does UVM_VMM_READY lose Macs? Two sessions at once, kboot and kboot2, each on its own Mac: the same plain uvm-start with today's
# defaults, again and again, with a halt from inside the guest each time (or the VMM's power off when that doesn't end it within 20 s).
# One Mac only with UVM_VMM_READY=1, the other only without (kboot: with, kboot2: without; ROLE=swap in a later script turns that round).
# Up to 40 starts each, or until the Mac is lost; one ROW line per start, with the host's page time and free memory before it.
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
[ "${ROLE:-}" = swap ] && { [ -n "$ready" ] && ready= || ready=1; }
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
  how=forced
  if [ -s "vm-$k/ready.json" ]; then
    guest "$k" '/sbin/halt' > /dev/null 2>&1 &
    for _ in $(seq 200); do pgrep -x uvm-vmm-core > /dev/null || { how=halt; break; }; sleep 0.1; done
  fi
  [ "$how" = halt ] || down "$k"
  for _ in $(seq 100); do pgrep -x uvm-vmm-core > /dev/null || break; sleep 0.1; done
  echo "START $n ready=${ready:-off} file-used=$used times $row $(grep "^HOST $k " log/rows.txt | cut -d' ' -f3-) stop $how" | tee -a log/rows.txt
  rm -rf "vm-$k"
done
echo "DONE 40 starts with UVM_VMM_READY=${ready:-off}" | tee -a log/rows.txt
