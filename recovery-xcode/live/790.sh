#now
# The test's log, and what the VM does.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 40 'grep -v "^ *$" /tmp/bs2.txt | tail -1; tail -6 /uvm/work/test.log | cut -c1-220; tail -6 /uvm/work/uitest.log | cut -c1-220; ps axo %cpu,time,etime,command | sort -rn | sed -E "s|/Volumes/ios.*RuntimeRoot/||" | head -14 | cut -c1-130; uptime'
top -l 2 -s 3 -n 3 -o cpu -stats command,cpu,mem | tail -12
