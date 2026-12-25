# Recovery's base disk without the list of hashes, with hashes on the way, and with shasum after it (the VMM branch's way), in turns. No VM.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1
hostfs=$H/build/hostfs mnt=$PWD/speed; mkdir -p "$mnt"; "$B/get-basesystem.sh" | tail -1
dev=$(hdiutil attach -nobrowse -noverify -nomount -readonly -imagekey diskimage-class=CRawDiskImage BaseSystem.cdr | awk 'NR==1 {print $1}')
vol=$(python3 "$W/vmm/recovery/volumes.py" "$dev" | awk -F'\t' '$2 != "Preboot" {print $1; exit}'); sudo mount -t apfs -o rdonly,nobrowse "/dev/$vol" "$mnt"
sudo env ROOT="$mnt" GUEST="$W/vmm/guest/build" "$H/base-spec.sh" recovery > speed.spec; sudo "$hostfs" map speed.spec speed.map > /dev/null
try() { sudo rm -f speed.img speed.sums; sudo purge; local t0; t0=$(now)
  case $1 in four) sudo env HOSTFS_COPIERS=4 "$hostfs" copy speed.map speed.img ;; none) sudo "$hostfs" copy speed.map speed.img ;; way) sudo "$hostfs" copy speed.map speed.img speed.sums ;;
    after) sudo "$hostfs" copy speed.map speed.img; "$hostfs" list speed.map | cut -f2- | tr '\n' '\0' | sudo xargs -0 shasum -a 256 | LC_ALL=C sort -k2 > speed.sums ;; esac
  echo "BASE $1: $(echo "$(now) - $t0" | bc | cut -c1-5) s, $(wc -l < speed.sums 2> /dev/null) hashes, $(sudo cat speed.sums 2> /dev/null | shasum | cut -c1-12)"; }
for r in 1 2; do for k in none four way after; do try $k; done; done
sudo umount "$mnt"; hdiutil detach "$dev" > /dev/null; sudo rm -f speed.*
