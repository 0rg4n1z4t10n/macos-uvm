# HFS+ against APFS as the product starts: network card, NETKEY, and a guest that leaves its root disk alone when it is HFS+ (vmm/guest/disks.c).
# Until then the disk service tried to mount it a second time, with four programs, while the first command ran (005's trace). Six starts each, in turns,
# then a trace of each.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build && both_disks || exit 1
export NET=1; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"
for r in 1 2 3 4 5 6; do
  if ((r % 2)); then pair="hfs apfs"; else pair="apfs hfs"; fi
  for k in $pair; do one $k-$r; down $k-$r; rm -f "vm-$k-$r/boot.kc"; done
  python3 "$H/ci/pairs.py" log apfs hfs
done
for k in hfs apfs; do
  BOOT_ARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1 trace=300000 trace_typefilter=C3,C4,C1f,S0130" one $k-trace
  sudo python3 "$B/uvmctl.py" --vsock vm-$k-trace put "$W/vmm/guest/build/ktrace" /tmp/ktrace; guest $k-trace 'chmod 755 /tmp/ktrace; /tmp/ktrace' > trace-$k.txt
  gzip -c trace-$k.txt > log/trace-$k.txt.gz; down $k-trace
done
