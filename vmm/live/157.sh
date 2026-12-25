# Process 1 with and without dyld, more boots in turn, up to a web answer.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" KCBOOT=1
for i in 3 4 5; do web dynamic dynamic-$i PID1=uvm-init; web static static-$i; done
