# Place recovery's kernel collection ourselves and compare with boot.efi's copy in the capture.
cd "$OUT"
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh" > /dev/null 2>&1
disk=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage vm/uvmrec.cdr | awk 'NR==1 {print $1}')
pre=$(python3 "$GITHUB_WORKSPACE/vmm/recovery/volumes.py" "$disk" | awk -F'\t' '$2 == "Preboot" {print $1}')
sudo mkdir -p /tmp/kbpre && sudo mount -t apfs -o rdonly "/dev/$pre" /tmp/kbpre
sudo find /tmp/kbpre -name "*.kc*" -exec ls -la {} \;
kc=$(sudo find /tmp/kbpre -path "*boot/System/Library/KernelCollections/BootKernelExtensions.kc" | head -1)
mkdir -p kc && sudo cp "$kc" kc/boot.kc && sudo chmod a+r kc/boot.kc
sudo umount /tmp/kbpre; hdiutil detach "$disk" > /dev/null
time python3 "$GITHUB_WORKSPACE/vmm/tools/kcload.py" kc/boot.kc kdump
