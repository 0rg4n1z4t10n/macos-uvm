# 2 MB pages in small steps (two Macs went silent around a VM start with them): the host alone, a tiny guest, then the direct boot. The pauses let each line leave the Mac.
# A step on which a Mac was lost isn't tried again. log/2mb-ok tells the next scripts that all went well.
lost=$(cat log/192-lost*.log 2>/dev/null | grep '^== step' | tail -1)
done=$(cat log/192-lost*.log 2>/dev/null | grep -c '^== step')
[ "$done" -gt 0 ] && { echo "a Mac was lost at: $lost; leaving 2 MB pages out"; exit 0; }
step() { echo "== step $(date -u +%T) $*"; sleep 9; }
step "host alone, 128 MB"; ./superalloc 128 32
step "host alone, 1 GB"; ./superalloc 1024 64
step "tiny guest, plain, 64 MB"; ./hvbench -t 40 -m 64 -b valloc -r run mem | tail -1
step "tiny guest, 64 MB in 2 MB pages"; ./hvbench -t 40 -m 64 -b superpage -r run mem | tail -1
step "tiny guest, 512 MB in 2 MB pages"; ./hvbench -t 40 -m 512 -b superpage -r run mem | tail -1
step "direct boot, 1 GB in 2 MB pages"
"$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh" kc-2mb-a PID1=1 FB=0 KCBOOT=1 BOOT_TIMEOUT=45 UVM_VMM_MEM=superpage UVM_VMM_MEM_MB=1024
grep -h "2 MB pages" log/vmm-kc-2mb-a.err
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
grep -q "UVM-SHELL ready" log/serial-kc-2mb-a.log && touch log/2mb-ok && echo ok > log/2mb-ok
