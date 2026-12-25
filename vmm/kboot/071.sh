# Everything together against today's defaults, taking turns, eight starts, both through direct-boot.sh with the network card:
# all: HFS+ root (vmm/hostbase), static process 1 (PID1=uvm), PAGE_CHUNK=1, PAGES_LATER=5000, on top of the defaults;
# def: today's defaults (APFS root, process 1 = uvm-init, shorter driver list, FRESH_MEMORY, the kernel thread's arguments).
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -o hostbench "$W/vmm/tools/hostbench.c"
"$B/get-basesystem.sh"
PID1=uvm-init EARLY='' JOB="agent net dns" UNCOMPRESS="System/Library/dyld usr/lib/dyld" INSPECT=0 "$W/vmm/recovery/mkrecovery.sh" BaseSystem.cdr apfs.cdr facts.txt | grep mkrecovery | tail -2
VMM_CORE=/usr/bin/true "$B/direct-boot.sh" apfs.cdr kit > /dev/null; cat kit/boot-uuid
dev=$(hdiutil attach -nobrowse -noverify -nomount -readonly -imagekey diskimage-class=CRawDiskImage BaseSystem.cdr | awk 'NR==1 {print $1}')
vol=$(python3 "$W/vmm/recovery/volumes.py" "$dev" | awk -F'\t' '$2 != "Preboot" {print $1; exit}')
mkdir -p mnt; sudo mount -t apfs -o rdonly,nobrowse "/dev/$vol" "$PWD/mnt"
t=$(now); sudo env ROOT="$PWD/mnt" KERNEL="$PWD/kit/boot.kc" "$H/hostbase.sh" image hfs recovery > hostbase.log 2>&1 || { tail -20 hostbase.log; sudo umount "$PWD/mnt"; hdiutil detach "$dev"; exit 1; }
echo "HFS+ disk built in $(python3 -c "print('%.0f' % ($(now) - $t))") s"
sudo umount "$PWD/mnt"; hdiutil detach "$dev" > /dev/null; sudo chown -R "$(id -u)" hfs
python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"
ls -ls apfs.cdr hfs/disk.img
./hostbench apfs.cdr
export NET=1
one() {
  local k=$1 dir=vm-$1
  mkdir -p "$dir"; cp kit/boot.kc "$dir/"
  case $k in
    all-*) sed -n 's/.*"volume": "\([^"]*\)".*/media=\1/p' hfs/image.json | head -1 > "$dir/boot-uuid"
      boot "$k" env UVM_VMM_PAGE_CHUNK=1 UVM_VMM_PAGES_LATER=5000 "$B/direct-boot.sh" hfs/disk.img "$dir" ;;
    def-*) cp kit/boot-uuid "$dir/"; boot "$k" "$B/direct-boot.sh" apfs.cdr "$dir" ;;
  esac
  down "$k"; rm -f "$dir/boot.kc"
}
for r in 1 2 3 4; do
  if ((r % 2)); then one all-$r; one def-$r; else one def-$r; one all-$r; fi
done
./hostbench apfs.cdr
python3 - <<'P'
import re
rows = [l.split() for l in open("log/rows.txt") if l.startswith("ROW")]
for k in ("all", "def"):
    v = [float(r[3]) for r in rows if r[1].startswith(k + "-") and r[3] != "-"]
    print("%s: first command %s, average %.2f s over %d" % (k, " ".join("%.2f" % x for x in v), sum(v) / len(v) if v else 0, len(v)))
P
