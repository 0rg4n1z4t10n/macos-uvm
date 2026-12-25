#now
# 735 gives its VM 9 GB, and the Mac with its 14 hardly answers: note how far it got and end it.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
sysctl -n vm.swapusage; vm_stat | grep -E "Pages free|occupied by comp|outs|File-backed"
g -t 25 'grep -vE "^ *$" /tmp/bs.txt | cut -c1-140 | uniq | tail -3; cut -c1-150 /tmp/profile.txt | tail -16'
pkill -f cmd-735.sh; down
