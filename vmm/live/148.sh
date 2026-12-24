# What the kernel does from exec of process 1 to main(), from the kernel's own trace since boot: file lookups, reads, faults, system calls.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" NETKEY=$KEY KCBOOT=1
image trace BOOT_ARGS="serial=0 trace=300000 trace_typefilter=C3,C4,C1f,S0130"
uc put "$GITHUB_WORKSPACE/vmm/guest/build/ktrace" /tmp/ktrace; uc exec -- /bin/chmod 755 /tmp/ktrace; mkdir -p log
uc exec -- /tmp/ktrace > log/ktrace.txt; wc -l log/ktrace.txt; uc exec -- cat /var/run/uvm-init.txt
grep -c LOOKUP log/ktrace.txt; echo "== lookups"; grep LOOKUP log/ktrace.txt | head -150 | cut -c1-150
echo "== kinds"; awk '{print $4}' log/ktrace.txt | sort | uniq -c | sort -rn | head -40
gzip -kf log/ktrace.txt
