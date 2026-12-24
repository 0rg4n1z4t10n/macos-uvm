#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
for i in 1 2 3 4; do vmsh -t 40 'uptime; sysctl kern.memorystatus_level vm.page_free_count vm.page_pageable_external_count vm.page_pageable_internal_count vm.compressor_mode; cat /tmp/bs.txt | tail -4; ps axo pid,ppid,%cpu,time,rss,command | sort -k3 -nr | head -22 | sed -E "s#/uvm/runtime.*RuntimeRoot#RT#" | cut -c1-130; ls -t /Library/Logs/DiagnosticReports | head; ps axo rss | awk "{s+=\$1} END {print s/1024, NR}"' && break; done
