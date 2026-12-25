#now
# Ends 234, whose starts take a minute each, and goes on with 8 s per start: whoever is killed is killed in the first seconds, before the hashes are there.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; pkill -f cmd-234.sh; sleep 1; for d in $(ls -td vm-hfs-new-* | head -2); do "$B/direct-boot.sh" --stop "$d" > /dev/null 2>&1; done; for i in $(seq 40); do pgrep -f uvm-vmm-core > /dev/null || break; sleep 0.5; done; pgrep -fl uvm-vmm-core | cut -c1-80
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; HFS=hfsearly
for r in $(seq 51 66); do
  WEB="/usr/local/uvm/early $r" BOOT_ARGS="$KCARGS" one hfs-new-$r | grep ROW | cut -c1-90; grep -h "programs in" vm-hfs-new-$r/ready.err | sed 's/ [a-z_A-Z-]* still runs/ ./g' | cut -c1-600; grep -h "commands wait" vm-hfs-new-$r/vmm.err
  echo "again: $(guest hfs-new-$r "/usr/local/uvm/early $r 2>&1; dmesg | grep -c 'sending SIGKILL'; sysctl -n kern.bootargs" | tr '\n' ' ' | sed 's/ [a-z_A-Z-]* still runs/ ./g' | cut -c1-400)"; down hfs-new-$r; rm -f "vm-hfs-new-$r/boot.kc"
done
