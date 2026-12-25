#now
# How far the iPhone's start is.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 25 'grep -vE "^ *$" /tmp/bs.txt | cut -c1-140 | uniq | tail -3; cut -c1-150 /tmp/profile.txt | tail -22'
top -l 2 -n 4 -s 4 -o cpu -stats command,cpu,mem,cmprs | tail -13 | grep -E "Load|CPU us|Phys|VM:|Disks|%CPU|uvm|kernel|run"
