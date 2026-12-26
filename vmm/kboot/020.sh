# kcboot idles: read max_cpus_initialized and startup_phase (addresses from the KDK's kernel symbols).
cd "$OUT"
addr() { awk -v s="$1" '$3 == s {print $1}' kernel.syms | head -1; }
peek=""; for s in _max_cpus_initialized _startup_phase _machine_info; do a=$(addr $s); echo "$s 0x$a"; [ -n "$a" ] && peek="$peek$(printf '%#x' $((0x$a - 0xffffff8000000000))),"; done
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
"$T" kcboot-peek2 PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=40 KCBOOT=1 UVM_VMM_TRACE=15 UVM_VMM_PEEK="${peek%,}"
grep -a "peek" vm/vmm.err | tail -6
grep -E " _startup_|STARTUP" kernel.syms | head -5
