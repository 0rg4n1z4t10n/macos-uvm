# Does an HFS+ root start sooner than APFS? The same recovery files and the same kernel both ways, taken in turns, five starts each.
# Stands alone. Settings: direct-boot.sh's, plus the shorter driver list and small page steps (vmm/kernel/settings.sh: trim, chunk).
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
. "$H/ci/hfs.sh"; build && both_disks || exit 1
BOOT_ARGS="serial=3 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1" one hfs-log
[ -s vm-hfs-log/ready.json ] || { down hfs-log; exit 1; }
guest hfs-log 'mount; df -m /; sysctl kern.dyld_flags; cat /var/run/uvm-init.txt'; down hfs-log
for r in 1 2 3 4 5; do
  if ((r % 2)); then pair="hfs apfs"; else pair="apfs hfs"; fi
  for k in $pair; do one $k-$r; down $k-$r; rm -f "vm-$k-$r/boot.kc"; done
  python3 "$W/vmm/kernel/steps.py" log apfs hfs < log/rows.txt
done
