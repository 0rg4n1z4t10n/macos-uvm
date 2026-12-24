# On the HFS+ base with the fast settings: services as copies of process 1 in place of new programs (uvm.fork), and a second process that has the disk read ahead what comes next (uvm.warm). Six starts each, in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"
mounted() {
  dev=$(hdiutil attach -nobrowse -noverify -nomount -readonly -imagekey diskimage-class=CRawDiskImage BaseSystem.cdr | awk 'NR==1 {print $1}')
  vol=$(python3 "$W/vmm/recovery/volumes.py" "$dev" | awk -F'\t' '$2 != "Preboot" {print $1; exit}')
  mkdir -p mnt; sudo mount -t apfs -o rdonly,nobrowse "/dev/$vol" "$PWD/mnt"; "$@"
  sudo umount "$PWD/mnt"; hdiutil detach "$dev" > /dev/null
}
hfsimage() { sudo rm -rf "$1"; sudo env ROOT="$PWD/mnt" KERNEL="$PWD/kit/boot.kc" ${EXTRA:+EXTRA=$EXTRA} ${WARM:+WARM=$WARM} ${CACHE_HASHES:+CACHE_HASHES=$CACHE_HASHES} ${LIBNETWORK:+LIBNETWORK=$LIBNETWORK} "$H/hostbase.sh" image "$1" recovery | cut -c1-160; sudo chown -R "$(id -u)" "$1"; }
"$B/get-basesystem.sh"; rm -f "$W/vmm/guest/build/warm"
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
[ -f hfs/disk.img ] || mounted hfsimage hfs
python3 "$B/cachemap.py" /System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld/dyld_shared_cache_x86_64{,.0?}
BOOT_ARGS="$KCARGS" one hfs-list; vm() { sudo python3 "$B/uvmctl.py" --vsock vm-hfs-list "$@"; }
vm put "$W/vmm/guest/build/resident" /tmp/resident; vm exec -- /bin/chmod 755 /tmp/resident; mkdir -p lists; args=()
for f in /usr/lib/dyld /usr/local/uvm/uvm-init /System/Library/dyld/dyld_shared_cache_x86_64 /System/Library/dyld/dyld_shared_cache_x86_64.01 /usr/local/uvm/uvm-net /bin/sh /bin/bash /usr/bin/true; do
  l=lists/$(basename $f); vm exec -- /tmp/resident -l $f 2> $l.err > $l; tail -1 $l.err; args+=("$f=$l")
done
guest hfs-list 'ps axo pid,ppid,command'
python3 "$B/warm.py" "${args[@]}" > "$W/vmm/guest/build/warm"; wc -lc "$W/vmm/guest/build/warm"; awk '!/^\//{s += $2} END {print s / 1024 " MB listed"}' "$W/vmm/guest/build/warm"; cp "$W/vmm/guest/build/warm" log/warm.txt
down hfs-list; mounted hfsimage hfs
for r in 1 2 3 4 5 6; do
  case $((r % 3)) in 0) o="old fork warm" ;; 1) o="fork warm old" ;; 2) o="warm old fork" ;; esac
  for k in $o; do
    case $k in old) a="uvm.fork=0 uvm.warm=0" ;; fork) a="uvm.warm=0" ;; warm) a="" ;; esac
    BOOT_ARGS="$KCARGS $a" one hfs-$k-$r; down hfs-$k-$r; rm -f "vm-hfs-$k-$r/boot.kc"
  done
done
python3 - <<'P'
import re, statistics
rows = {}
for l in open("log/rows.txt"):
    m = re.match(r"ROW hfs-(old|fork|warm)-\d+ +([\d.]+) ([\d.]+)", l)
    if m: rows.setdefault(m[1], []).append((float(m[2]), float(m[3])))
for k, v in rows.items(): print("%-5s ready %.2f first command %.2f (%s)" % (k, statistics.median(a for a, _ in v), statistics.median(b for _, b in v), " ".join("%.2f" % b for _, b in v)))
P
