# The rest of the 20 starts of 233 and 234 (nine there) with the VMM's kernel change; 45 s for every program to end.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; . "$W/vmm/live/bases.sh"; base hfslater; HFS=hfslater
early() { # TAG SEED [BOOT ARGUMENT]
  WEB="/usr/local/uvm/early $2" BOOT_ARGS="$KCARGS${3:+ $3}" one hfs-$1 | grep ROW | cut -c1-120
  grep -h "programs in" vm-hfs-$1/ready.err | cut -c1-900; grep -h "commands wait" vm-hfs-$1/vmm.err; echo "again: $(guest hfs-$1 "/usr/local/uvm/early $2 2>&1; dmesg | grep -c 'sending SIGKILL'; sysctl -n kern.bootargs" | tr '\n' ' ' | cut -c1-700)"; down hfs-$1; rm -f "vm-hfs-$1/boot.kc"
}
for r in $(seq 41 51); do early new-$r $r; done
