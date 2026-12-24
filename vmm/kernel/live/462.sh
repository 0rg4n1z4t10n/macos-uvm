# The two changes that kcboot makes to the loaded collection, checked without a VM: against XNU's own code for the pointers (kcprep_check),
# and what is in the kext list (kclist.py). Then a boot with messages for each of them.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
C=$K/linux/collection; mkdir -p xnu/osfmk/mach
curl -fsSL --retry 3 -o xnu/osfmk/mach/dyld_kernel_fixups.h https://raw.githubusercontent.com/apple-oss-distributions/xnu/xnu-11417.140.69/osfmk/mach/dyld_kernel_fixups.h
"$C/kcprep_check.sh" "$PWD/xnu" "$GITHUB_WORKSPACE/vmm/hv" "$PWD/kcprep_check" 2>&1 | grep -E "error|warning" | head
"$PWD/kcprep_check" "$main/kc/image.kc" 2>&1 | tail -5
python3 -I "$C/kclist.py" "$main/kc/image.kc" 2>&1 | cut -c1-900
said() { grep -a "^kcboot: " vm/vmm.err; grep -aiE "panic|can.t alloc|fail" vm/serial.log | grep -v ACM | head -5 | cut -c1-160; }
quick image link-log UVM_VMM_LINKEDIT=0 BOOT_ARGS="serial=3 delay_above_gb=1 max_valid_dma_addr=512"; said
quick image trim-log UVM_VMM_TRIM=1 BOOT_ARGS="serial=3${quick#serial=0}"; said
best image best-log BOOT_ARGS="serial=3 delay_above_gb=1 max_valid_dma_addr=512"; said
"$B/vm-down.sh"
