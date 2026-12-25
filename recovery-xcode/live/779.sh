#now
# End 778: no iOS at that path.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
ctl get /uvm/work/test.log log/test-778.log; pkill -f cmd-778.sh; down
