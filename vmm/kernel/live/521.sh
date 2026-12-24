# 520 found neither place in Apple's kernel: the clock's wait is somewhere else, and the panic buffer is asked for twice. Counts first, then the same comparison:
# the product's set (best) against clock, kld, logs, panic, pool and nbuf1 together (cut).
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export FIRSTCMD='date -u; /usr/sbin/sysctl kern.boottime'
pages best+clock; grep -h "30 s in\|clock's driver" "$main/log/vmm-best+clock-p.txt"; echo "HOST TIME $(date -u)"; cat log/after-best+clock-p.txt
pages cut; grep -h "panic buffer" "$main/log/vmm-cut-p.txt"; TURN=c turns 5 best cut; cat log/rows.txt
