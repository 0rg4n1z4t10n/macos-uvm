# The start after a kill that now and then ends by itself: the VM's own files from before it are kept, and it is tried again with them.
#starts 12
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; none_runs; w=/usr/local/uvm/uvm-init; k=ay; rm -rf vm-$k; export UVM_VMM_STACK=1
# In 056 pgrep had probably missed a VMM that ran; how often does it?
(while sleep 0.2; do p=$(cat vm-$k/uvm-vmm.pid 2> /dev/null) && ps -o command= -p "$p" | grep -q uvm-vmm-core || continue
  pgrep -f uvm-vmm-core > /dev/null; r=$?; case "$r $(ps -o stat= -o command= -p "$p")" in "0 "*) echo found ;; *" Z"*) ;; *uvm-vmm-core*) echo "missed, $r, $(date +%T), again $(pgrep -f uvm-vmm-core > /dev/null; echo $?)" ;; esac; done > log/looks.txt) & looks=$!
up() { boot $k "$B/uvm-start" base/disk.img vm-$k 2>&1 | grep ROW | cut -c1-40; [ -s vm-$k/ready.json ]; }
up; for i in $(seq 10); do
  (guest $k "$w writable /usr/local; rm -rf /usr/local/n*; mkdir -p /usr/local/n$i; cd /usr/local/n$i; (dd if=/dev/zero of=big bs=1m count=300 2> /dev/null) & (while :; do cp -R /usr/share/zoneinfo z; rm -r z; done) & (while :; do sync; sleep 0.2; done) & for f in \$(seq 90000); do echo \$f > f\$f; done" > /dev/null 2>&1) & writer=$!
  sleep "$(python3 -c 'import random; print(round(random.uniform(1, 4), 1))')"; pkill -9 -f uvm-vmm-core; none_runs; wait $writer; rm -f before; cp -c vm-$k/disk.writes before
  up && continue
  vmms | cut -c1-80; tail -1 vm-$k/ready.err; for t in $(seq 20); do guest $k "echo it answers after all" 2> /dev/null && break; sleep 1; done; cat vm-$k/start.log vm-$k/ready.err | tail -5 | cut -c1-200
  echo "kill $i: the next start ended by itself"; grep -a "uvm-vmm:" vm-$k/vmm.err | cut -c1-500; cp vm-$k/vmm.err log/vmm-ended$i.err
  for again in 1 2 3; do pkill -9 -f uvm-vmm-core; none_runs; cp -c before vm-$k/disk.writes; up && echo "again $again: starts" || { echo "again $again: ended"; grep -a "uvm-vmm:" vm-$k/vmm.err | cut -c1-500; }; done
  pkill -9 -f uvm-vmm-core; none_runs; cp -c before vm-$k/disk.writes; BOOT_ARGS="serial=3 delay_above_gb=1 nbuf=1024 lq_nslots=2 max_valid_dma_addr=512 keepsyms=1" up || echo "with messages: ended"
  tr -d '\r' < vm-$k/serial.log | grep -a -A25 "panic(\|hfs\|jnl" | head -50 | cut -c1-200; break
done
echo "$i kills of 10"; "$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs; rm -f before
kill $looks; echo "looks by pgrep: $(grep -c found log/looks.txt) found the VMM, $(grep -c missed log/looks.txt) missed it"; grep missed log/looks.txt | head
