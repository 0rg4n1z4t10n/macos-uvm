# virtio-blk disks with -W on the process 1 image, two boots each, against AHCI.
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
base=(PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W)
for v in a b; do
  "$T" recblk-$v "${base[@]}" RECDEV=virtio-blk
  "$T" allblk-$v "${base[@]}" RECDEV=virtio-blk OCDEV=virtio-blk DATADEV=virtio-blk
  "$T" ahci-$v "${base[@]}"
done
grep -a -A3 "panic(" log/serial-recblk-a.log | head -5
