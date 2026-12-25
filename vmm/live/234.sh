#now
# 233 with 45 s for the programs in place of 8: many hadn't ended on a cold disk. early comes on a layer's disk. Ends 233 first, which has the figures without the change.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; pkill -f cmd-233.sh; sleep 1; for d in $(ls -td vm-hfs-new-* | head -2); do "$B/direct-boot.sh" --stop "$d" > /dev/null 2>&1; done; for i in $(seq 40); do pgrep -f uvm-vmm-core > /dev/null || break; sleep 0.5; done; pgrep -fl uvm-vmm-core | cut -c1-80
build || exit 1; export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; HFS=hfsearly
rm -rf early; mkdir early; cp "$W/vmm/guest/build/early" "$W/vmm/guest/build/early-kill" early/; echo '{"order": 10}' > early/uvm-layer.json; hdiutil create -quiet -ov -srcfolder early -fs HFS+ -volname early -layout GPTSPUD -format UDRW early.dmg
early() { # TAG SEED [BOOT ARGUMENT]
  WEB="/Volumes/early/early $2" DISKS=early.dmg:ro BOOT_ARGS="$KCARGS uvm.layers=1${3:+ $3}" one hfs-$1 | grep ROW | cut -c1-120
  grep -h "programs in" vm-hfs-$1/ready.err | cut -c1-1400; grep -h "commands wait" vm-hfs-$1/vmm.err; echo "again: $(guest hfs-$1 "/Volumes/early/early $2 2>&1; dmesg | grep -c 'sending SIGKILL'; sysctl -n kern.bootargs" | tr '\n' ' ' | cut -c1-700)"; down hfs-$1; rm -f "vm-hfs-$1/boot.kc"
}
UVM_VMM_KILL_UNSIGNED=1 early kill-31 31 uvm.hold=0; early hold-31 31 uvm.hold=1
for r in $(seq 31 50); do early new-$r $r; done
