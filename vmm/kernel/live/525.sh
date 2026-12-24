# few: 24 more drivers left out that a runner without a window has no use for (sets/runner.txt). Does it start, and with how many pages?
# Then: what holds the start up once the clock's wait and the start's own code are gone (new)? The VMM's samples, then the kernel's own trace.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
ls -l "$W"/vmm/guest/build | awk '{print $5, $9}'; export EXTRA=+nest+low256; pages new+ready+few; KIND=prof try new+ready p; KIND=kt try new+ready t
