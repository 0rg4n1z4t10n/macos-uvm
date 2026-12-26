# Extremes for the minimal base: our program as process 1 (no launchd), launchd with only our job, and the current image.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
up() { "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; s=$SECONDS; env REBUILD=1 BOOT_TIMEOUT=200 "$@" "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh"; echo "== $tag: shell ready $((SECONDS - s)) s after vm-up started (includes the image build)"; t=$SECONDS; vmsh -t 30 'echo pong; ps ax | wc -l'; echo "== $tag: first command answered in $((SECONDS - t)) s"; grep -a -E "UVM-|Darwin Kernel" vm/serial.log | head -8; cp vm/serial.log "log/serial-$tag.log"; cp vm/facts.txt "log/facts-$tag.txt" 2>/dev/null; }
tag=pid1; up FB=0 PID1=1
vmsh 'mount; ls /Volumes; ifconfig -a | grep -E "^[a-z]|ether"'
tag=launchd-only; up FB=0 DISABLE=.
vmsh 'launchctl list | wc -l; ps ax'
tag=base; up FB=0
