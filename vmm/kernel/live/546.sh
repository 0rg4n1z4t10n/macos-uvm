# With memory from the holding process (kept): as before (ask), the kernel's first time from us, and on top no slide (slide) and no search for Apple's own hypervisor (hcalls). Then a trace.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
supply; keeper 2048
TURN=f turns 5 new+kept+ask new+kept new+kept+slide+hcalls; keeper 0
grep -h "slide of\|first time\|asks the" "$main"/log/vmm-new+kept*f1.txt; cat log/rows.txt
