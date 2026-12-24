# 2 MB pages in small steps (two Macs stopped around a VM start with them): the host alone, a tiny guest, then uvm-vmm. The pauses let each line leave the Mac.
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
t=$GITHUB_WORKSPACE/vmm/tools
clang -O2 -o superalloc "$t/superalloc.c" && clang -O2 -o hvbench "$t/hvbench.c" -framework Hypervisor && codesign -f -s - --entitlements "$t/hv.entitlements" hvbench || exit 1
say() { echo "== $(date -u +%T) $*"; sleep 9; }
say "cost of one exit"; ./hvbench -t 40 -n 20000 exit
say "several vCPUs touching memory at once"; ./hvbench -t 40 -m 128 par
sudo purge; vm_stat | grep free
say "host alone, 128 MB"; ./superalloc 128 32
say "host alone, 1 GB"; ./superalloc 1024 64
for r in run until; do say "tiny guest, plain, $r"; ./hvbench -t 40 -m 64 -b valloc -r $r mem | tail -1; done
say "tiny guest, 64 MB in 2 MB pages"; ./hvbench -t 40 -m 64 -b superpage -r run mem | tail -1
say "the same with run_until"; ./hvbench -t 40 -m 64 -b superpage -r until mem | tail -1
say "tiny guest, 512 MB"; ./hvbench -t 40 -m 512 -b superpage -r until mem | tail -1
export TOUCH=400; T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0 FWNAME=BHYVE-min UVM_VMM_RUN_UNTIL=1)
for mb in 256 1024 0; do
  sudo purge; say "uvm-vmm, UVM_VMM_MEM_MB=$mb"
  "$T" sp-$mb "${base[@]}" UVM_VMM_MEM=superpage UVM_VMM_MEM_MB=$mb
  grep -h "2 MB pages" log/vmm-sp-$mb.err
done
