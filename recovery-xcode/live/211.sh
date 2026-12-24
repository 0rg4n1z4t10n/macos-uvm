#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
vmsh -t 20 'uptime; ps axo pid,ppid,%cpu,time,rss,command | sort -k3 -nr | head -14 | sed -E "s#/uvm/runtime.*RuntimeRoot#RT#" | cut -c1-140; ps axo command | grep -c RuntimeRoot'
vmsh -t 20 'cd /var/root/Library/Logs/CoreSimulator/; ls -la */ */CrashReporter/DiagnosticLogs /var/root/Library/Logs/DiagnosticReports | tail -25; grep -iE "backboard|metal|render|display" */system.log | tail -15 | cut -c1-260; tail -5 CoreSimulator.log | cut -c1-300; sysctl vm.swapusage; vm_stat | head -6'
tail -4 vm/serial.log | cut -c1-200; ps axo %cpu,time,command | grep uvm-vmm-core | grep -v sudo | cut -c1-40
