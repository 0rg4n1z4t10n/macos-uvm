# Why the last VM doesn't stop.
cd "$OUT"; ps -axo pid,stat,etime,time,command | grep -a "[u]vm-vmm-core" | cut -c1-400
p=$(pgrep -f uvm-vmm-core | head -1); "$GITHUB_WORKSPACE/vmm/ci/direct-boot.sh" --stop vm-r1024; echo "stop: $?"; ls -la vm-r1024 | head -30; tail -5 vm-r1024/vmm.err | cut -c1-200
[ -n "$p" ] && sample "$p" 1 2> /dev/null | sed -n '/Call graph/,/Total number/p' | cut -c1-150 | head -80
pkill -9 -f uvm-vmm-core; sleep 1; pgrep -fl uvm-vmm-core | cut -c1-80
