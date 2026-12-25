#now
# What else runs on the Mac beside the VM.
top -l 2 -n 14 -s 5 -o cpu -stats command,cpu,cpu_others,csw,mem,threads,time | tail -15; ps -axo %cpu,time,command | sort -rn | head -8 | cut -c1-120; sysctl machdep.cpu.brand_string hw.ncpu hw.memsize kern.hv_support vm.loadavg
