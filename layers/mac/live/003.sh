# The tests of the tools that Actions jobs use most, in two VMs, one after the other.
. "$GITHUB_WORKSPACE/layers/mac/lib.sh"
tests one basics node python git java cmake go
tests two basics cc rust ruby git go cmake
grep -h "^FAIL\|^DONE" log/test-*.log
