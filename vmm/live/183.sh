# 2 MB pages in small steps (two Macs went silent around a VM start with them): the host alone, a tiny guest, then the direct boot. The pauses let each line leave the Mac.
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
clang -O2 -o superalloc "$GITHUB_WORKSPACE/vmm/tools/superalloc.c" || exit 1
say() { echo "== $(date -u +%T) $*"; sleep 9; }
say "host alone, 128 MB"; ./superalloc 128 32
say "host alone, 1 GB"; ./superalloc 1024 64
say "tiny guest, plain"; ./hvbench -t 40 -m 64 -b valloc -r run mem | tail -1
say "tiny guest, 64 MB in 2 MB pages"; ./hvbench -t 40 -m 64 -b superpage -r run mem | tail -1
say "tiny guest, 512 MB"; ./hvbench -t 40 -m 512 -b superpage -r run mem | tail -1
export TOUCH=400
for mb in 256 1024; do
  say "uvm-vmm, UVM_VMM_MEM_MB=$mb"
  "$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh" sp-$mb PID1=1 FB=0 KCBOOT=1 BOOT_TIMEOUT=45 UVM_VMM_MEM=superpage UVM_VMM_MEM_MB=$mb
  grep -h "2 MB pages" log/vmm-sp-$mb.err
done
