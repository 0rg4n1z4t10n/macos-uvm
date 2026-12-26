# Does macOS 26's kernel take an HFS+ disk of ours as its root? Runs on macos-26-intel with that Mac's own recovery. Two starts with messages, HFS+ first,
# then three each in turns. The APFS disk keeps its library cache packed here (no repack.sh), so the totals aren't a fair race; disk to root is.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
sw_vers
dev=$(diskutil list | awk '/Recovery/ {print $NF; exit}'); perl -e 'alarm shift; exec @ARGV' 60 sudo diskutil mount readOnly "$dev"
dmg=$(sudo find "$(diskutil info "$dev" | awk -F': *' '/Mount Point/ {print $2}')" -maxdepth 3 -name BaseSystem.dmg | head -1)
[ -n "$dmg" ] || { echo "no recovery image on $dev"; diskutil list; exit 1; }
sudo cp "$dmg" BaseSystem.dmg && sudo chown "$USER" BaseSystem.dmg && hdiutil convert -quiet BaseSystem.dmg -format UDTO -o BaseSystem; rm -f BaseSystem.dmg
sudo diskutil unmount "$dev"
REPACK='' both_disks || exit 1
export NET=1; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"
log="serial=3 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"
for k in hfs apfs; do
  BOOT_ARGS=$log one $k-log; grep -a "Darwin Kernel Version\|mountroot\|panic\|BSD root" "vm-$k-log/serial.log" | head -6 | cut -c1-200
  [ -s vm-$k-log/ready.json ] && guest $k-log 'sw_vers; mount; df -m /; sysctl kern.dyld_flags'; down $k-log
done
[ -s vm-hfs-log/ready.json ] || exit 1
for r in 1 2 3; do
  if ((r % 2)); then pair="hfs apfs"; else pair="apfs hfs"; fi
  for k in $pair; do one $k-$r; down $k-$r; rm -f "vm-$k-$r/boot.kc"; done
  python3 "$H/ci/pairs.py" log apfs hfs
done
