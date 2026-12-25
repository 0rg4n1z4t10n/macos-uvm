#now
# How far the test is.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 40 'for t in test uitest; do echo "== $t"; tail -5 /uvm/work/$t.log 2> /dev/null | cut -c1-250; done; ps axo time,%cpu,command | grep RuntimeRoot | sort -k2 -rn | head -8 | sed -E "s|/Volumes/ios.*RuntimeRoot/||" | cut -c1-100; ps ax | grep -c RuntimeRoot'
top -l 1 -n 1 | grep -E "CPU us|Phys"
