# Where the rest goes: the VMM's samples and the guest's trace of one start with all of it.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
hvmap steps kit/boot.kc; sleep 5; keeper 1024; kept_test 10; sleep 5; KIND=prof try new+kept+slide+hcalls p; KIND=both try new+kept+slide+hcalls b; keeper 0; cat log/rows.txt
