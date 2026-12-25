#now
# End 771: iOS registers its widgets again beside the tests, as it has another path than on the Mac.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
ctl get /uvm/work/test.log log/test-771.log; pkill -f cmd-771.sh; down
