# Why the first command after the start takes 0.25 s longer on HFS+ (004): the kernel's own trace of one start each, up to that command.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"
for k in hfs apfs; do
  BOOT_ARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1 trace=300000 trace_typefilter=C3,C4,C1f,S0130" one $k-trace
  python3 "$B/uvmctl.py" --vsock vm-$k-trace put "$W/vmm/guest/build/ktrace" /tmp/ktrace; guest $k-trace 'chmod 755 /tmp/ktrace; /tmp/ktrace' > trace-$k.txt
  wc -l trace-$k.txt; awk '{print $4}' trace-$k.txt | sort | uniq -c | sort -rn | head -12
  gzip -c trace-$k.txt > log/trace-$k.txt.gz
  for i in 1 2 3; do now > a; guest $k-trace true; now | cat a - | awk 'NR == 1 {a = $1} END {printf "command %.3f s\n", $1 - a}'; done
  guest $k-trace 'cd /tmp; for i in 1 2 3; do time /bin/sh -c true; done; time /usr/bin/true; ls -lO /bin/sh /bin/bash /usr/bin/true' 2>&1 | grep -v "^$\|user\|sys"
  down $k-trace
done
