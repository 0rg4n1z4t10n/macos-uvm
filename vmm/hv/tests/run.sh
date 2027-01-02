#!/bin/sh
# Tests the VMM's devices on Linux, without a VM: the device sources run
# against a made-up guest.
#
#   tests/run.sh [plain|asan|tsan]...   unit tests (all three by default)
#   tests/run.sh corpus [target]...     replays the inputs in fuzz/corpus
#   tests/run.sh fuzz [seconds] [target]...
#                                       looks for new ones (30 s each); what it
#                                       finds goes to $OUT/<target>.found
#
# JOBS limits how many targets run at once, OUT is where the build goes.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
hv=$(dirname "$here")
out=${OUT:-$(mktemp -d)}
mkdir -p "$out"
[ $# -gt 0 ] || set -- plain asan tsan

warn="-Wall -Wextra -Wno-unused-parameter -Wno-sign-compare"
# The VMM's own Makefile leaves these off too.
vmm_warn="-w"
inc="-I$here/shim -I$hv/linux/include -isystem $hv/src/include"
units=${UNITS:-"vsock publish fs console block map ahci disks callout chips mevent uart board smc nvram insn vmx kcprep ready net_vmnet net_tap"}
targets="virtio_blk virtio_rnd virtio_net virtio_console virtio_sock virtio_fs fuse ahci_hd ahci_cd board chipset insn"

sources() {
  lib=
  virtio="virtio.c virtio_ring.c"
  board="pci_emul.c mem.c inout.c pci_irq.c ioapic.c pci_hostbridge.c pci_fbuf.c pci_uart.c pci_lpc.c uart_emul.c
    atkbdc.c applesmc.c fwctl.c pm.c post.c"
  chips="vmm/vmm_ioport.c vmm/vmm_lapic.c vmm/vmm_callout.c vmm/io/vatpic.c vmm/io/vatpit.c vmm/io/vhpet.c vmm/io/vioapic.c
    vmm/io/vlapic.c vmm/io/vpmtmr.c vmm/io/vrtc.c"
  case $1 in
    test_vsock) t="testvm.c guest_vsock.c test_vsock.c"; v="$virtio pci_virtio_sock.c"; d="-I$here"; lib=-lm ;;
    test_publish) t="test_publish.c"; v="publish.c"; d="-DBOOT_WAIT=3000 -DANSWER_WAIT=1500" ;;
    test_fs) t="testvm.c test_fs.c"; v="$virtio pci_virtio_fs.c fuse_server.c share_watch.c"; d="" ;;
    test_console) t="testvm.c test_console.c"; v="$virtio pci_virtio_console.c"; d="" ;;
    test_block) t="testvm.c test_block.c"; v="$virtio pci_virtio_block.c block_if.c block_map.c block_cow.c first_write.c md5c.c"; d="" ;;
    test_kcprep) t="test_kcprep.c"; v="firmware/kcprep.c"; d="" ;;
    test_ready) t="test_ready.c"; v="firmware/ready.c"; d="" ;;
    test_map) t="test_map.c"; v="block_map.c block_cow.c"; d="-DLOCK_WAIT=100" ;;
    test_ahci) t="testvm.c test_ahci.c"; v="pci_ahci.c block_if.c block_map.c block_cow.c first_write.c md5c.c"; d="" ;;
    test_disks) t="testvm.c test_disks.c"; v="$virtio pci_virtio_block.c pci_ahci.c block_if.c block_map.c block_cow.c first_write.c md5c.c"; d="" ;;
    test_board) t="board.c test_board.c"; v="$board"; d="" ;;
    test_smc) t="test_smc.c"; v=""; d="" ;;
    test_nvram) t="test_nvram.c"; v=""; d="" ;;
    test_callout) t="test_callout.c mach.c"; v="vmm/vmm_callout.c"; d="" ;;
    test_chips) t="test_chips.c chips.c mach.c"; v="$chips"; d="" ;;
    test_insn) t="test_insn.c insn.c"; v="vmm/vmm_instruction_emul.c"; d="-fno-pie"; lib="-no-pie -Wl,--no-warn-rwx-segments" ;;
    test_vmx) t="test_vmx.c mach.c"; d="-I$here/shim-hv"
      v="$chips vmm/vmm.c vmm/x86.c vmm/vmm_mem.c vmm/vmm_host.c vmm/vmm_stat.c vmm/vmm_instruction_emul.c vmm/intel/vmx.c vmm/intel/vmcs.c vmm/intel/vmx_msr.c" ;;
    test_mevent) t="test_mevent.c kqueue.c"; v="mevent.c"; d="" ;;
    test_uart) t="test_uart.c kqueue.c"; v="uart_emul.c mevent.c"; d="" ;;
    test_net_vmnet) t="testvm.c net_host.c test_net.c"; v="$virtio pci_virtio_net.c pci_virtio_net_vmnet.c net_vmnet.c net_unixgram.c md5c.c"; d="-DNET_VMNET -fblocks"; lib=-lBlocksRuntime ;;
    test_net_tap) t="testvm.c net_host.c test_net.c"; v="$virtio pci_virtio_net.c net_unixgram.c md5c.c"; d=-DNET_TAP ;;
    virtio_blk) t="testvm.c fuzz/fuzz_virtio.c"; v="$virtio pci_virtio_block.c block_if.c block_map.c block_cow.c first_write.c md5c.c"; d="-DDEV_blk -DRAM_SIZE=(1u<<20)" ;;
    virtio_rnd) t="testvm.c fuzz/fuzz_virtio.c"; v="$virtio pci_virtio_rnd.c"; d="-DDEV_rnd -DRAM_SIZE=(1u<<20)" ;;
    virtio_net) t="testvm.c net_host.c fuzz/fuzz_virtio.c"; v="$virtio pci_virtio_net.c pci_virtio_net_vmnet.c net_vmnet.c net_unixgram.c md5c.c"; d="-DDEV_net -DRAM_SIZE=(1u<<20) -DNET_VMNET -fblocks"; lib=-lBlocksRuntime ;;
    virtio_console) t="testvm.c fuzz/fuzz_virtio.c"; v="$virtio pci_virtio_console.c"; d="-DDEV_console -DRAM_SIZE=(1u<<20)" ;;
    virtio_sock) t="testvm.c fuzz/fuzz_virtio.c"; v="$virtio pci_virtio_sock.c"; d="-DDEV_sock -DRAM_SIZE=(1u<<20)" ;;
    virtio_fs) t="testvm.c fuzz/fuzz_virtio.c"; v="$virtio pci_virtio_fs.c fuse_server.c share_watch.c"; d="-DDEV_fs -DRAM_SIZE=(1u<<20)" ;;
    fuse) t="testvm.c fuzz/fuzz_fuse.c"; v="$virtio fuse_server.c"; d="-DRAM_SIZE=(1u<<20)" ;;
    ahci_hd) t="testvm.c fuzz/fuzz_ahci.c"; v="pci_ahci.c block_if.c block_map.c block_cow.c first_write.c md5c.c"; d="-DATAPI=0 -DRAM_SIZE=(1u<<20)" ;;
    ahci_cd) t="testvm.c fuzz/fuzz_ahci.c"; v="pci_ahci.c block_if.c block_map.c block_cow.c first_write.c md5c.c"; d="-DATAPI=1 -DRAM_SIZE=(1u<<20)" ;;
    board) t="board.c fuzz/fuzz_board.c"; v="$board"; d="" ;;
    chipset) t="chips.c mach.c fuzz/fuzz_chipset.c"; v="$chips"; d="" ;;
    insn) t="insn.c fuzz/fuzz_insn.c"; v="vmm/vmm_instruction_emul.c"; d="-fno-pie"; lib="-no-pie -Wl,--no-warn-rwx-segments" ;;
    *) echo "unknown target $1" >&2; exit 2 ;;
  esac
}

# build <target> <output> <compiler and flags>
build() {
  target=$1 bin=$2; shift 2
  sources "$target"
  obj=$bin.o.d; mkdir -p "$obj"
  objs=
  for f in $v; do
    o=$obj/$(basename "$f" .c).v.o
    "$@" -std=gnu11 -D_GNU_SOURCE -g -fno-common -fno-omit-frame-pointer $vmm_warn $d \
      -DXHYVE_CONFIG_ASSERT -include "$hv/linux/include/compat.h" $inc -c "$hv/src/lib/$f" -o "$o"
    objs="$objs $o"
  done
  for f in $t $extra; do
    o=$obj/$(basename "$f" .c).t.o
    "$@" -std=gnu11 -D_GNU_SOURCE -g -fno-common -fno-omit-frame-pointer $warn $d \
      $inc -c "$here/$f" -o "$o"
    objs="$objs $o"
  done
  "$@" $objs -o "$bin" $lib -lpthread
}

unit() {
  # What the VMM leaves behind when it exits isn't a leak.
  export ASAN_OPTIONS=detect_leaks=0
  extra=
  for variant in "$@"; do
    case $variant in
      plain) san="-O2"; scale=1 ;;
      asan) san="-O1 -fsanitize=address,undefined -fno-sanitize-recover=undefined -fno-sanitize=alignment,shift-base"; scale=4 ;;
      # The fences order guest and device; tsan only sees the acquire/release pairs.
      tsan) san="-O1 -fsanitize=thread -Wno-tsan"; scale=8 ;;
      *) echo "unknown variant $variant" >&2; exit 2 ;;
    esac
    for name in $units; do
      # The network cards look at their state without locks by design.
      case $variant-$name in tsan-net_*) continue ;; esac
      # Blocks, which vmnet's functions take, need clang.
      cc=${CC:-gcc}; [ "$name" != net_vmnet ] || cc=${FUZZ_CC:-clang}
      build "test_$name" "$out/$name-$variant" $cc $san
      echo "== $name, $variant"
      TEST_SCALE=$scale "$out/$name-$variant"
    done
  done
}

san="-O1 -fsanitize=address,undefined -fno-sanitize-recover=undefined -fno-sanitize=alignment,function,shift-base"
export ASAN_OPTIONS=detect_leaks=0:abort_on_error=0 UBSAN_OPTIONS=print_stacktrace=1

run_corpus() {
  extra="fuzz/quiet.c fuzz/replay.c"
  build "$1" "$out/$1-replay" ${FUZZ_CC:-clang} $san
  mkdir -p "$here/fuzz/corpus/$1"
  echo "== $1: $("$out/$1-replay" "$here/fuzz/corpus/$1" 2>&1)" || { "$out/$1-replay" "$here/fuzz/corpus/$1"; return 1; }
}

run_fuzz() {
  extra=fuzz/quiet.c
  build "$2" "$out/$2-fuzz" ${FUZZ_CC:-clang} $san -fsanitize=fuzzer
  mkdir -p "$out/$2.corpus" "$out/$2.found" "$here/fuzz/corpus/$2"
  if "$out/$2-fuzz" -max_total_time="$1" -max_len=2048 -timeout=20 -rss_limit_mb=4096 -print_final_stats=1 \
      -artifact_prefix="$out/$2.found/" "$out/$2.corpus" "$here/fuzz/corpus/$2" > "$out/$2.log" 2>&1; then
    echo "== $2: $(grep -a 'cov:' "$out/$2.log" | tail -1)"
  else
    echo "== $2: FAILED, see $out/$2.log"
    grep -a -E 'ERROR|SUMMARY|runtime error|CHECK failed|assertion failed|^    #[0-9]+ .*(macos-uvm)' "$out/$2.log" | cut -c1-200 | head -14
    return 1
  fi
}

# parallel <function and arguments before the target> -- <targets>
parallel() {
  fn=; while [ "$1" != -- ]; do fn="$fn $1"; shift; done; shift
  jobs=${JOBS:-2} running=0 fail=0 pids=
  for t in "$@"; do
    if [ $running -ge "$jobs" ]; then
      set +e; first=${pids%% *}; wait "$first" || fail=1; set -e
      pids=${pids#* }; running=$((running - 1))
    fi
    ( $fn "$t" ) &
    pids="$pids$! "; running=$((running + 1))
  done
  for p in $pids; do wait "$p" || fail=1; done
  return $fail
}

case $1 in
  corpus) shift; [ $# -gt 0 ] || set -- $targets; parallel run_corpus -- "$@" ;;
  fuzz) shift; seconds=30
    case ${1:-} in [0-9]*) seconds=$1; shift ;; esac
    [ $# -gt 0 ] || set -- $targets
    parallel run_fuzz "$seconds" -- "$@" ;;
  *) unit "$@" ;;
esac
