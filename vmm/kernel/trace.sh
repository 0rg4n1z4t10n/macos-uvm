# Sourced by live scripts, in $OUT: starts of the fastest set (HFS+ root, static process 1, vmm/hostbase/ci/hfs.sh), untraced and traced.
# plain N: as the product. traced N prof|kt|both: with the VMM's samples, the kernel's own trace, or both. What comes out is in log/trace-N.*, for tools/budget.py.
main=$OUT; mkdir -p "$OUT/trace/log"; cd "$OUT/trace" || exit 1
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"
T=$W/vmm/tools
# With OLD_DISK=1 also hfsold (old in as()): the library cache's signature with hashes for all of it, and the longer list of what to read ahead.
hfs_disk() {
  [ -f hfs/disk.img ] && return
  build && "$B/get-basesystem.sh" && VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null || return 1
  dev=$(hdiutil attach -nobrowse -noverify -nomount -readonly -imagekey diskimage-class=CRawDiskImage BaseSystem.cdr | awk 'NR==1 {print $1}')
  vol=$(python3 "$W/vmm/recovery/volumes.py" "$dev" | awk -F'\t' '$2 != "Preboot" {print $1; exit}')
  mkdir -p mnt; sudo mount -t apfs -o rdonly,nobrowse "/dev/$vol" "$PWD/mnt"
  sudo env ROOT="$PWD/mnt" KERNEL="$PWD/kit/boot.kc" "$H/hostbase.sh" image hfs recovery
  [ -z "${OLD_DISK:-}" ] || sudo env ROOT="$PWD/mnt" KERNEL="$PWD/kit/boot.kc" CACHE_HASHES=all WARM="$W/vmm/kernel/sets/warm-before.txt" "$H/hostbase.sh" image hfsold recovery
  sudo umount "$PWD/mnt"; hdiutil detach "$dev" > /dev/null
  sudo chown -R "$(id -u)" hfs*; [ -f hfs/disk.img ] && python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY" && ls -l hfs/disk.img kit
}
export NET=1; SYM=''
echo "client: wait-ready -- COMMAND (0.2 s less than in 503 and before). ROW: agent, first command, first command from the VMM's start"
bootargs="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"
kdebug="trace=600000 trace_typefilter=C1,C3,C4,C5,C7,C0x1f"
plain() { fresh "$1"; speed "$1"; one "hfs-$1"; [ -z "${UVM_VMM_TOUCHED:-}" ] || echo "PAGES $1 $(wc -l < "$UVM_VMM_TOUCHED") first uses of a page up to the first command" | tee -a log/rows.txt; after "$1"; keep "$1"; }
# The VMM's messages go straight to the logs, which are saved while the VM runs: a lost Mac takes the rest along.
# How quick the Mac is right before the start.
speed() { [ -x hostspeed ] || cc -O2 -o hostspeed "$T/hostspeed.c"; echo "HOST $1 $(./hostspeed)" | tee -a log/rows.txt; }
fresh() { mkdir -p "vm-hfs-$1"; ln -sf "$main/log/vmm-$1.txt" "vm-hfs-$1/vmm.err"; }
# The first real work after the first command: a name lookup with an HTTP answer, and memory that is locked.
after() {
  local d=vm-hfs-$1; [ -s "$d/ready.json" ] || return
  local uc=(sudo python3 "$B/uvmctl.py" --vsock "$d")
  "${uc[@]}" put -m 755 "$W/vmm/guest/build/lookup" /tmp/lookup; "${uc[@]}" put -m 755 "$W/vmm/guest/build/memnow" /tmp/memnow
  "${uc[@]}" exec --timeout "${AFTER:-40}" -- /bin/sh -c "${FIRSTCMD:-/tmp/memnow ${FIRST:-}}; /tmp/lookup -t github.com; ${MEMNOW:+/tmp/memnow -w $MEMNOW}" 2> "$main/log/after-$1.txt" | python3 -c '
import sys, time
t0 = float(open(sys.argv[1]).read())
print("AFTER", sys.argv[2], " | ".join("%.2f %s" % (time.time() - t0, line.strip()) for line in iter(sys.stdin.readline, "")))' "$d/t0" "$1" | tee -a log/rows.txt
}
# When the first command began and ended, on the host's clock, for tools/budget.py.
client() { python3 -c '
import json, sys
t0 = float(open(sys.argv[1] + "/t0").read()); c = json.loads(open(sys.argv[1] + "/ready.json").read().splitlines()[1])
print("python %.6f\nend %.6f" % (t0 + c["t"] - c["command_ms"] / 1000, t0 + c["t"]))' "$1"; }
keep() { local d=vm-hfs-$1; sleep "${HOLD:-0}"; { cat "$d/t0"; grep "mark " "$d/vmm.err"; client "$d"; cat "$d/marks.txt"; } > "$main/log/trace-$1.txt" 2> /dev/null; cat log/rows.txt | tail -1; [ -n "${HELD:-}" ] || down "hfs-$1"; rm -f "$d/boot.kc"; }
traced() {
  [ -f "$main/kdkroot.txt" ] || "$W/vmm/kernel/kdk.sh" > "$main/kdkroot.txt" 2> "$main/log/kdk.txt" || return
  . "$main/kdkroot.txt"
  local n=$1 d=vm-hfs-$1 args=${BOOT_ARGS:-$bootargs}; fresh "$n"
  [ "$2" != prof ] && args="$args $kdebug"
  [ "$2" != kt ] && export UVM_VMM_PROF="$PWD/$d/prof" UVM_VMM_PROF_SLICE_MS=10
  BOOT_ARGS=$args one "hfs-$n"; unset UVM_VMM_PROF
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
# turns ROUNDS NAME...: untraced starts that take turns, each round in another order. A NAME is one or more of the changes in as(), joined
# with +, on top of the full set; next and cut (best and what is tried on top), new (cut and EXTRA, like +nest), best (the product's set), most and all are the ones that are named there. Long names don't fit into a socket's path. ahead (or ahead1, ahead2: with so many of the other processors) needs the list of touched for the same rest.
as() {
  local part set='' rest all=${1//light/new+sums+nodt+fips}; all=${all//new/cut${EXTRA:-}}; all=${all//next/best+tables+kld+logs+low256}; all=${all//cut/best+kld+clock+logs+panic+nbuf1}; all=${all//best/most+link+prod} args=$bootargs; all=${all//most/all+buf+kexts}; all=${all//all/hash+low+read256+here+late}; env=''
  for part in ${all//+/ }; do
    case $part in
      full) ;;
      ahead*) rest=+$1+; rest=${rest/+$part+/+}; rest=${rest#+}; env+="UVM_VMM_AHEAD=$PWD/touched-${rest%+}.txt"$'\n'
        [ "$part" = ahead ] || env+="UVM_VMM_AHEAD_CPUS=${part#ahead}"$'\n' ;;
      ready) rest=+$1+; rest=${rest/+ready+/+}; rest=${rest#+}; env+="UVM_VMM_READY=$PWD/ready-${rest%+}.kc"$'\n' ;;
      sums) env+="UVM_VMM_PANIC_KEXTS=0"$'\n' ;;
      nodt) env+="UVM_VMM_DTRACE=0"$'\n' ;;
      fips) env+="UVM_VMM_SELF_TESTS=0"$'\n' ;;
      nobox) env+="UVM_VMM_SANDBOX=0"$'\n' ;;
      kept) env+="UVM_VMM_MEM_KEEPER=1"$'\n' ;;
      own) env+="UVM_VMM_READY_HOW=own"$'\n' ;;
      whole) env+="UVM_VMM_READY_HOW=read"$'\n' ;;
      touched) rest=+$1+; rest=${rest/+touched+/+}; rest=${rest#+}; env+="UVM_VMM_TOUCHED=$PWD/touched-${rest%+}.txt"$'\n' ;;
      read*) set+=",preheat_min_bytes=32768:$((${part#read} * 1024))"; env+="UVM_VMM_FAST_IPI=1"$'\n' ;;
      ipi) env+="UVM_VMM_FAST_IPI=1"$'\n' ;;
      hash) set+=",vm_page_bucket_count=131072" ;;
      hash4) set+=",vm_page_bucket_count=262144" ;;
      low*) part=${part#low}; env+="UVM_VMM_LOWMEM=${part:-512}"$'\n'; args=${args/ max_valid_dma_addr=512/} ;;
      link) env+="UVM_VMM_LINKEDIT=0"$'\n'; args=${args/ keepsyms=1/} ;;
      kexts) env+="UVM_VMM_KEXTS=$W/vmm/kernel/sets/loaded.txt"$'\n' ;;
      prod) env+="UVM_VMM_KEXTS=$W/vmm/kernel/sets/product.txt"$'\n' ;;
      few) env+="UVM_VMM_KEXTS=$W/vmm/kernel/sets/runner.txt"$'\n' ;;
      nortc) env+="UVM_VMM_KEXTS=$W/vmm/kernel/sets/noclock.txt"$'\n' ;;
      buf) args+=" nbuf=2048" ;;
      nbuf1) args=${args/ nbuf=2048/ nbuf=1024} ;;
      pool) args+=" mbuf_pool=64" ;;
      colors1) args+=" colors=1" ;;
      clump2) args+=" clump_size=2" ;;
      reuse) args+=" colors=1 clump_size=2" ;;
      old) env+="HFS=hfsold"$'\n' ;;
      tables) env+="UVM_VMM_FRESH_TABLES=1"$'\n' ;;
      ask) env+="UVM_VMM_CLOCK_ASK=1"$'\n' ;;
      leaves) args+=" hcalls=0" ;;
      trim) env+="UVM_VMM_SLIDE=0"$'\n'; args+=" hcalls=0" ;;
      slide) env+="UVM_VMM_SLIDE=0"$'\n' ;;
      panic) env+="UVM_VMM_FRESH_PANIC=1"$'\n' ;;
      kld) env+="UVM_VMM_KEEP_KLD=1"$'\n' ;;
      nest) env+="UVM_VMM_WHOLE_NEST=1"$'\n' ;;
      clock) env+="UVM_VMM_CLOCK_LATER=1"$'\n' ;;
      logs) args+=" lq_nslots=2" ;;
      nodelay) args=${args/ delay_above_gb=1/} ;;
      now) env+="UVM_VMM_PAGES_LATER=0"$'\n' ;;
      apple) env+="UVM_VMM_PAGES_LATER=0"$'\n'"UVM_VMM_PAGES_PRIORITY=0"$'\n' ;;
      thread) env+="UVM_VMM_PAGES_LATER=0"$'\n'"UVM_VMM_PAGES_PRIORITY=20"$'\n' ;;
      late) env+="UVM_VMM_PAGES_PRIORITY=20"$'\n' ;;
      here) env+="UVM_VMM_READ_NOW=128"$'\n' ;;
      lazy) env+="UVM_VMM_LAZY_TIMER=1"$'\n' ;;
      copynow) set+=",vm_object_copy_delayed_paging_wait_disable=0:1" ;;
      nopin) env+="UVM_VMM_VIRTIO_PIN=0"$'\n' ;;
      *) echo "no change $part"; return 1 ;;
    esac
  done
  [ "$args" = "$bootargs" ] || env+="BOOT_ARGS=$args"$'\n'
  [ -z "$set" ] || env+="UVM_VMM_SET=${set#,}"
}
try() { local env line; as "$1" || return; [ $((${#1} + ${#2})) -le 22 ] || { echo "ROW $1-$2: the name is too long for the path of a socket"; return 1; }; ( while IFS= read -r line; do [ -n "$line" ] && export "${line?}"; done <<< "$env"; if [ -n "${KIND:-}" ]; then traced "$1-$2" "$KIND"; else plain "$1-$2"; fi ); }
# KIND=prof, kt or both: traced starts instead.
# lists NAME...: one start for each that writes the list for ahead; it stays up until the put-off page structs are set up too.
lists() { local n; for n in "$@"; do HOLD=8 try "touched+$n" "${TURN:-}0"; sudo chmod a+r "touched-$n.txt"; wc -l "touched-$n.txt"; done; }
# pages NAME...: one start for each that counts how many pages the guest uses up to the first command's answer.
pages() { local n; for n in "$@"; do UVM_VMM_TOUCHED=$main/log/pages-$n.txt try "$n" p; done; }
turns() {
  local rounds=$1 r i; shift; local names=("$@")
  for ((r = 1; r <= rounds; r++)); do for ((i = 0; i < ${#names[@]}; i++)); do try "${names[$(((i + r - 1) % ${#names[@]}))]}" "${TURN:-}$r"; done; done
}
# supply [MOST]: how many 2 MB pages the Mac can give now. It gets them back.
hvmap() { [ -x hvmap ] || { clang -O2 -o hvmap "$T/hvmap.c" -framework Hypervisor && codesign -f -s - --entitlements "$T/hv.entitlements" hvmap; } || return; ./hvmap "$@"; }
supply() { hvmap count "${1:-4096}" | tail -1 | tee -a log/rows.txt; }
# keeper MB: a process that holds that much memory in 2 MB pages for the starts to come (kept in as()). keeper 0 ends it.
keeper() {
  sudo pkill -x 'uvm-mem|uvm-mem-dirty'; [ "$1" = 0 ] && return
  sudo "$W/vmm/hv/build/${KEEPER:-uvm-mem}" "$1" > "$main/log/keeper.txt" 2>&1 &
  for _ in $(seq 100); do sleep 0.2; grep -q "ready\|no service" "$main/log/keeper.txt" && break; done; cat "$main/log/keeper.txt"
}
# kept_test ROUNDS: is a block that one process filled empty for the next? Needs keeper.
kept_test() { make -s -C "$W/vmm/hv" build/kept && sudo "$W/vmm/hv/build/kept" "$1" | tee -a log/rows.txt; tail -5 "$main/log/keeper.txt"; }
# kept_proof: the same after a process and after a VM that filled 1,000 MB, first with a uvm-mem that doesn't clear, which must be found NOT EMPTY.
kept_proof() {
  local k; make -s -C "$W/vmm/hv" build/uvm-mem-dirty || return
  for k in uvm-mem-dirty uvm-mem; do
    KEEPER=$k keeper 1536; echo "PROOF $k, after a process" | tee -a log/rows.txt; kept_test 2
    KEEPER=$k keeper 1536; job new+kept "x${#k}"; sleep 6; echo "PROOF $k, after a VM" | tee -a log/rows.txt; kept_test 1; keeper 0
  done
}
# vm_to_vm: VMs one after the other, each fills 1,000 MB, and the VMM of the next looks through every block it's lent (UVM_VMM_MEM_CHECK). "middle": powered off
# (SIGQUIT) while it fills. "quick": the next one starts while uvm-mem still clears. First two with a uvm-mem that doesn't clear, whose second has to say NOT EMPTY.
vm_to_vm() {
  local n=0 before="none" how k; make -s -C "$W/vmm/hv" build/uvm-mem-dirty || return
  for k in uvm-mem-dirty uvm-mem; do
    KEEPER=$k keeper 1536; before=none
    for how in $([ "$k" = uvm-mem ] && echo full middle full quick middle full full || echo full full); do
      n=$((n + 1)); vm_fill "v$n" "$how" "$k" "$before"; before=$how
    done
    keeper 0
  done
}
# kill_vmm: SIGKILL while the VM runs, as when a runner's job is cut off. The process may hang in the hypervisor for good (vmm/ci/stopvmm.sh), so this comes last.
kill_vmm() {
  local i; sudo pkill -KILL -x uvm-vmm-core
  for i in $(seq 60); do pgrep -x uvm-vmm-core > /dev/null || { echo "KILLED: gone after $((i / 2)) s" | tee -a log/rows.txt; return; }; sleep 0.5; done
  echo "KILLED: still there after 30 s: $(ps -o stat=,time= -p "$(pgrep -x uvm-vmm-core | head -1)")" | tee -a log/rows.txt; return 1
}
# kill_rounds: three VMs killed while they fill their memory; the VMM of the next looks through what it's lent, as in vm_to_vm.
kill_rounds() {
  local n before=none how; keeper 1536
  for n in 1 2 3 4; do
    how=kill; [ $n = 4 ] && how=full; vm_fill "k$n" $how uvm-mem $before; before=$how
    pgrep -x uvm-vmm-core > /dev/null && { echo "KILLED: no next VM; what uvm-mem still has:" | tee -a log/rows.txt; kept_test 1; break; }
  done
  keeper 0
}
# keeper_gone: a start without uvm-mem, a VM whose uvm-mem ends while it runs, and one whose uvm-mem is stopped and never answers: all have to go on with plain
# memory, the last after half a second.
keeper_gone() {
  local d=vm-hfs-new+kept-q2 uc; uc=(sudo python3 "$B/uvmctl.py" --vsock "$d")
  keeper 0; try new+kept q1; echo "GONE q1: $(grep -c "no memory from uvm-mem" "$main/log/vmm-new+kept-q1.txt") says that there is none" | tee -a log/rows.txt
  keeper 1024; ( export HELD=1; try new+kept q2 ); "${uc[@]}" put -m 755 "$W/vmm/guest/build/memnow" /tmp/memnow
  "${uc[@]}" exec --timeout 200 -- /tmp/memnow 200; keeper 0; echo "GONE q2: $("${uc[@]}" exec --timeout 200 -- /tmp/memnow 600 2>&1 | tail -1); $(grep "more memory from" "$d/vmm.err")" | tee -a log/rows.txt
  down hfs-new+kept-q2
  keeper 512; sudo pkill -STOP -x uvm-mem; try new+kept q3; sudo pkill -CONT -x uvm-mem; keeper 0
  echo "GONE q3: $(grep -h "to answer\|memory from" "$main/log/vmm-new+kept-q3.txt" | paste -sd";" -)" | tee -a log/rows.txt
}
vm_fill() { # TURN HOW KEEPER BEFORE
  local d=vm-hfs-new+kept-$1 done uc; uc=(sudo python3 "$B/uvmctl.py" --vsock "$d")
  ( export UVM_VMM_MEM_CHECK=1 HELD=1; try new+kept "$1" ) > /dev/null
  "${uc[@]}" put -m 755 "$W/vmm/guest/build/memnow" /tmp/memnow
  "${uc[@]}" exec --timeout 200 -- /tmp/memnow 1000 > "fill-$1.txt" 2>&1 & local w=$!
  case $2 in middle) sleep 3 ;; kill) sleep 3; kill_vmm ;; *) wait $w ;; esac
  done=$(grep -c "0 pages wrong" "fill-$1.txt"); down "hfs-new+kept-$1"; wait $w 2> /dev/null
  echo "VMTOVM $3 $1 after a VM that was: $4; $(grep "looked through" "$d/vmm.err" | sort -t' ' -k2n | tail -1 | cut -d' ' -f2-); fill finished: $done" | tee -a log/rows.txt
  [ "$2" = quick ] || sleep 6; tail -1 "$main/log/keeper.txt"
}
# A layer with this Mac's clang, linker and the SDK's C headers, for job. It stays on this Mac.
tools_layer() {
  [ -f tools.dmg ] && return
  local c sdk f; c=$(dirname "$(xcrun -f clang)"); sdk=$(xcrun --show-sdk-path); rm -rf tools; mkdir -p tools/bin tools/lib tools/sdk/usr
  for f in clang ld; do lipo -thin x86_64 "$c/$f" -output "tools/bin/$f" 2> /dev/null || cp "$c/$f" "tools/bin/$f"; done
  cp -R "$c/../lib/clang" tools/lib/; rm -rf tools/lib/clang/*/lib; for f in "$c"/../lib/*.dylib; do otool -L "$c/clang" "$c/ld" | grep -q "$(basename "$f")" && cp "$f" tools/lib/; done
  cp -R "$sdk/usr/include" "$sdk/usr/lib" tools/sdk/usr/; cp "$sdk"/SDKSettings.* tools/sdk/; echo '{"path": ["bin"]}' > tools/uvm-layer.json; du -sh tools
  hdiutil create -quiet -srcfolder tools -volname tools -fs HFS+ -format UDRW -layout GPTSPUD tools.dmg
}
# job NAME TURN: a start of NAME, then the same small job each time: 1000 MB used for the first time, 12 C files compiled and linked. JOB lines, in ms.
job() {
  local d=vm-hfs-$1-$2; tools_layer; ( export DISKS=tools.dmg:ro HELD=1; bootargs="$bootargs uvm.layers=1"; try "$1" "$2" )
  if [ -s "$d/ready.json" ]; then
    local uc=(sudo python3 "$B/uvmctl.py" --vsock "$d") t0 t1 t2; "${uc[@]}" put -m 755 "$W/vmm/guest/build/memnow" /tmp/memnow
    "${uc[@]}" put "$W/vmm/guest/memnow.c" /tmp/memnow.c
    t0=$(now); "${uc[@]}" exec --timeout 280 -- /tmp/memnow 1000; t1=$(now)
    "${uc[@]}" exec --timeout 280 -- /bin/sh -c 'cd /tmp; o=; for i in 1 2 3 4 5 6 7 8 9 10 11 12; do sed "s/main(int/main$i(int/" memnow.c > f$i.c; clang -O2 -isysroot /Volumes/tools/sdk -c f$i.c -o f$i.o || exit 1; o="$o f$i.o"; done
      clang -O2 -isysroot /Volumes/tools/sdk memnow.c $o -o built 2> link.txt || { sort -u link.txt | head -5; exit 1; }; ./built 1'; echo "exit $?"; t2=$(now)
    python3 -c 'import sys; a, b, c = map(float, sys.argv[3:]); print("JOB %s %s fill %d compile %d all %d ms" % (sys.argv[1], sys.argv[2], (b - a) * 1e3, (c - b) * 1e3, (c - a) * 1e3))' "$1" "$2" "$t0" "$t1" "$t2" | tee -a log/rows.txt
  fi
  down "hfs-$1-$2"
}
