# Sourced by live scripts, in $OUT: starts of the fastest set (HFS+ root, static process 1, vmm/hostbase/ci/hfs.sh), untraced and traced.
# plain N: as the product. traced N prof|kt|both: with the VMM's samples, the kernel's own trace, or both. What comes out is in log/trace-N.*, for tools/budget.py.
main=$OUT; mkdir -p "$OUT/trace/log"; cd "$OUT/trace" || exit 1
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; . "$main/kdkroot.txt"
T=$W/vmm/tools
hfs_disk() {
  [ -f hfs/disk.img ] && return
  build && "$B/get-basesystem.sh" && VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null || return 1
  dev=$(hdiutil attach -nobrowse -noverify -nomount -readonly -imagekey diskimage-class=CRawDiskImage BaseSystem.cdr | awk 'NR==1 {print $1}')
  vol=$(python3 "$W/vmm/recovery/volumes.py" "$dev" | awk -F'\t' '$2 != "Preboot" {print $1; exit}')
  mkdir -p mnt; sudo mount -t apfs -o rdonly,nobrowse "/dev/$vol" "$PWD/mnt"
  sudo env ROOT="$PWD/mnt" KERNEL="$PWD/kit/boot.kc" "$H/hostbase.sh" image hfs recovery; sudo umount "$PWD/mnt"; hdiutil detach "$dev" > /dev/null
  sudo chown -R "$(id -u)" hfs; [ -f hfs/disk.img ] && python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY" && ls -l hfs/disk.img kit
}
export NET=1; SYM=''
bootargs="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"
kdebug="trace=500000 trace_typefilter=S0105,S0106,S010c,S0130,S0140,C3,C4,C5,C7,C1f"
plain() { mkdir -p "vm-hfs-$1"; UVMCTL_TIMES=$PWD/vm-hfs-$1/ctl.txt one "hfs-$1"; keep "$1"; }
keep() { local d=vm-hfs-$1; { cat "$d/t0"; grep "mark " "$d/vmm.err"; cat "$d/ctl.txt" "$d/marks.txt"; } > "$main/log/trace-$1.txt" 2> /dev/null; cat log/rows.txt | tail -1; down "hfs-$1"; rm -f "$d/boot.kc"; }
traced() {
  local n=$1 d=vm-hfs-$1 args=$bootargs; mkdir -p "$d"
  [ "$2" != prof ] && args="$bootargs $kdebug"
  [ "$2" != kt ] && export UVM_VMM_PROF="$PWD/$d/prof" UVM_VMM_PROF_SLICE_MS=10
  UVMCTL_TIMES=$PWD/$d/ctl.txt BOOT_ARGS=$args one "hfs-$n"; unset UVM_VMM_PROF
  if [ "$2" != prof ]; then
    sudo python3 "$B/uvmctl.py" --vsock "$d" put -m 755 "$W/vmm/guest/build/ktrace" /tmp/ktrace
    sudo python3 "$B/uvmctl.py" --vsock "$d" exec --timeout 60 -- /tmp/ktrace -b > "$d/kt" && python3 "$T/ktpack.py" "$d/kt" "$main/log/trace-$n.kt.xz"; ls -l "$d/kt"
  fi
  keep "$n"
  if [ "$2" != kt ]; then
    sudo chown "$USER" "$d/prof"
    python3 "$T/kprof.py" "$d/prof" --kdk "$KDKROOT" $SYM --t0 "@$d/t0" --dump "$main/log/trace-$n.prof.json.gz" $([ -s "$d/kt" ] && echo "--ktrace $d/kt") 2>&1 | grep -v "not the guest's build"
  fi
  rm -f "$d/kt" "$d/prof"; ls -l "$main"/log/trace-"$n".*
}
# with KC COMMAND...: the same with collection kc/KC.kc.
with() { local kc=$1; shift; mkdir -p "kit-$kc"; [ -f "kit-$kc/boot.kc" ] || { cp "$main/kc/$kc.kc" "kit-$kc/boot.kc"; python3 "$W/vmm/guest/netkey.py" "kit-$kc/boot.kc" "$KEY"; }; 
  SYM=''; [ "$kc" = serial-loaded ] && { k=$(sed -n 's/^KERNEL=\([^ ]*\).*/\1/p' "$main/kernel-serial.txt"); nm -n "$k" > ours.nm; SYM="--sym kernel=$PWD/ours.nm,$k"; }
  KIT=kit-$kc "$@"; SYM=''; }
