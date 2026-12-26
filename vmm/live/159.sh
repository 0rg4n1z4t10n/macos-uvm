# The kernel's trace again, now that the guest no longer counts as Apple-internal: lookups per process, and exec to main() with and without dyld in process 1.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" NETKEY=$KEY KCBOOT=1
for p in uvm-init uvm; do
  image trace-$p PID1=$p BOOT_ARGS="serial=0 trace=300000 trace_typefilter=C3,C4,C1f,S0130"
  uc put "$GITHUB_WORKSPACE/vmm/guest/build/ktrace" /tmp/ktrace; uc exec -- /bin/chmod 755 /tmp/ktrace; mkdir -p log
  uc exec -- /tmp/ktrace > log/ktrace-$p.txt; uc exec -- cat /var/run/uvm-init.txt | tr '\n' ' '; echo; uc exec -- sysctl kern.dyld_flags
  grep LOOKUP log/ktrace-$p.txt | awk '{n[$2]++; if (!($2 in f)) {f[$2] = $1; o[++k] = $2}; l[$2] = $NF; t[$2] = $1} END {for (i = 1; i <= k; i++) print o[i], n[o[i]], "lookups from", f[o[i]], "to", t[o[i]], l[o[i]]}' | head -20
  grep LOOKUP log/ktrace-$p.txt | grep -m3 -E " (/sbin/launchd|/usr/local/uvm/uvm-init)$"; gzip -f log/ktrace-$p.txt
done
