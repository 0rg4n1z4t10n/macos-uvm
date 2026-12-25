# light: no read-only list of kexts for panic reports, no DTrace, no crypto self tests (all three seen to start in 529, the last one now without the function, since the boot argument
# changed nothing). First a start with samples, then rounds against the new set. AFTER has the time for 100 commands in a row.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export EXTRA=+nest FIRSTCMD="/bin/bash -c 'time for i in {1..100}; do /bin/ls / > /dev/null; done' 2>&1 | paste -sd ' ' -; /usr/sbin/sysctl kern.boottime"
KIND=prof try light p; grep -h "is left out\|not found" "$main"/log/vmm-light-p.txt; TURN=l turns 6 light new; cat log/rows.txt
