#now
cd "$OUT"; date; python3 "$VMM/ci/milestones.py" vm/serial.log | grep -v " - *$"; tail -12 vm/serial.log | cut -c1-180; ls -t vm/fb | head -2; tail -2 vm/vmm.err; ps axo etime,%cpu,rss,command | grep "vmm-core -A" | grep -v "grep\|sudo" | cut -c1-40; vm_stat | head -8; sysctl vm.swapusage
