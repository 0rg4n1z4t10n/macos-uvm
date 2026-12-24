# Our kernel, patched one step at a time, against the unmodified build. "serial": whole strings to the serial port (0001) and the
# two missing calls (0002); "mfree": the same plus 0003, unmapping freed boot memory in runs.
cd "$OUT"; . "$GITHUB_WORKSPACE/vmm/kernel/rounds.sh"; export BOOT_TIMEOUT=100
variant() { use_kc "$1-loaded"; opts=(BOOT_ARGS="serial=3 -unsafe_kernel_text"); }
rounds own serial mfree
