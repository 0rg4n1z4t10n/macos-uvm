# Boot arguments one at a time, on the original collection. serial=0 has no serial shell: read its vsock column. slide=0 puts the
# kernel at the bottom of memory: with a random slide it frees everything below itself page by page (pmap_lowmem_finalize).
cd "$OUT"; . "$GITHUB_WORKSPACE/vmm/kernel/rounds.sh"; use_kc apple; export BOOT_TIMEOUT=60
variant() {
  case $1 in
    slide0) opts=(BOOT_ARGS="serial=3 slide=0") ;;
    serial0) opts=(BOOT_ARGS="serial=0") ;;
    noiolog) opts=(BOOT_ARGS="serial=0x13") ;;
    nbuf) opts=(BOOT_ARGS="serial=3 nbuf=1024") ;;
  esac
}
rounds ref slide0 serial0 noiolog nbuf
