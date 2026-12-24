# Recovery disk on virtio-blk with -W (MSI, no MSI-X capability): does the guest's driver survive, and what does it save (never ran as 032).
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0 VMM_FLAGS=-W FWNAME=BHYVE-min)
for v in a b; do
  "$T" vblk-$v "${base[@]}" RECDEV=virtio-blk
  grep -a -m1 -A2 "panic(" log/serial-vblk-$v.log | cut -c1-200
  "$T" ahci-$v "${base[@]}"
done
