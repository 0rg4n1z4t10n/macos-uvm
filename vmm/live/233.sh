# Programs that the kernel ends for a page without a hash, right after a start with the signature in two parts: as it was (kill), with the VMM's change (new, 20 starts), with commands held back (hold).
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
withearly() { sudo env KEEP='^nothing$' "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; for f in early early-kill; do printf 'file\t%s\t/usr/local/uvm/%s\t755\n' "$W/vmm/guest/build/$f" $f >> jobs.spec; done; EXTRA=$PWD/jobs.spec hfsimage "$1"; }
mounted withearly hfsearly; cat hfsearly/disk.img > /dev/null; HFS=hfsearly; mkdir -p log
early() { # TAG SEED [BOOT ARGUMENT]
  WEB="/usr/local/uvm/early $2" BOOT_ARGS="$KCARGS${3:+ $3}" one hfs-$1 | grep ROW | cut -c1-120
  grep -h "programs in" vm-hfs-$1/ready.err | cut -c1-900; grep -h "commands wait" vm-hfs-$1/vmm.err; echo "again: $(guest hfs-$1 "/usr/local/uvm/early $2 2>&1; dmesg | grep -c 'sending SIGKILL'; sysctl -n kern.bootargs" | tr '\n' ' ' | cut -c1-700)"; down hfs-$1; rm -f "vm-hfs-$1/boot.kc"
}
rm -f log/rows.txt; for r in 1 2 3; do UVM_VMM_KILL_UNSIGNED=1 early kill-$r $r uvm.hold=0; early new-$r $r; UVM_VMM_KILL_UNSIGNED=1 early hold-$r $r; done
for r in $(seq 4 20); do early new-$r $r; done
