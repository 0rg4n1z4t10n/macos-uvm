# The sandbox and the six other policy kexts really left out (UVM_VMM_SANDBOX=0; in 529 the VMM kept the security extensions among them). Does it start, with how many pages,
# and what does it save at the start and for 100 commands in a row (AFTER)?
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export EXTRA=+nest FIRSTCMD="/bin/bash -c 'time for i in {1..100}; do /bin/ls / > /dev/null; done' 2>&1 | paste -sd ' ' -; /usr/sbin/sysctl kern.boottime; /usr/bin/curl -sI https://github.com | head -1"
pages light light+nobox; grep -h "kexts left out" "$main"/log/vmm-light+nobox-p.txt; TURN=b turns 5 light light+nobox; cat log/rows.txt
