# What the guest kernel's own protections and extras cost, one by one on top of the new set (without the kept kernel): the read-only list of loaded kexts for panic reports,
# made read-only again after each load with a message to every processor (sums); the sandbox and six other policy kexts (nobox); crypto self tests (fips); DTrace (nodt).
# First whether each starts and its pages, then one start with samples, then rounds. AFTER has the time for 100 commands in a row.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export EXTRA=+nest FIRSTCMD="/bin/bash -c 'time for i in {1..100}; do /bin/ls / > /dev/null; done' 2>&1 | paste -sd ' ' -; /usr/sbin/sysctl kern.boottime"
pages new new+sums new+nodt new+fips new+nobox; grep -h "is left out\|not found" "$main"/log/vmm-new+{sums,nodt}-p.txt
KIND=prof try new+sums+nodt+fips p
TURN=s turns 5 new new+sums new+nodt new+fips new+nobox; cat log/rows.txt
