# Direct boot with 1 GB in 2 MB pages. log/2mb-ok tells the next scripts that it went well; if a Mac is lost here, it isn't tried again.
# The host alone gave out 1 GB in 2 MB pages in 2.5 s (first Mac of this session). That Mac was lost in hvbench's loop over fresh plain memory, before any VM with 2 MB pages.
cat log/192-lost*.log 2>/dev/null | grep -q "^== step.*direct boot" && { echo "a Mac was lost in the direct boot with 2 MB pages; leaving them out"; exit 0; }
echo "== step $(date -u +%T) direct boot, 1 GB in 2 MB pages"; sleep 9
"$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh" kc-2mb-a PID1=1 FB=0 KCBOOT=1 BOOT_TIMEOUT=45 UVM_VMM_MEM=superpage UVM_VMM_MEM_MB=1024
grep -h "2 MB pages" log/vmm-kc-2mb-a.err
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
grep -q "UVM-SHELL ready" log/serial-kc-2mb-a.log && echo ok > log/2mb-ok
