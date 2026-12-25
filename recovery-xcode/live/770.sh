#now
# End 759: its missing services keep the VM busy.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
ctl get /uvm/work/test.log log/test-759.log; pkill -f cmd-759.sh; down
