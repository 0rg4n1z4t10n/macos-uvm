#now
# Beside the build: what fills the VM's system log, and who uses the processors.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 50 'ls -la /var/log/system.log; wc -l < /var/log/system.log; tail -4000 /var/log/system.log | sed -E "s/^[A-Z][a-z]+ +[0-9]+ [0-9:]+ [^ ]+ //; s/[0-9]+/N/g" | cut -c1-130 | sort | uniq -c | sort -rn | head -14; ps axo time,%cpu,rss,command | sort -rn | head -12 | cut -c1-130; sysctl vm.swapusage vm.page_free_count; uptime'
