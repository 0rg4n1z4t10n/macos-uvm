# The same as 497 with our own kernel and with Apple's from the debug kit, both with the 79 drivers that recovery loads.
"$GITHUB_WORKSPACE/vmm/kernel/ours.sh" serial || exit 1
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; hfs_disk || exit 1
with serial-loaded plain o1; with apple-loaded plain l1; with serial-loaded traced both-o both; with apple-loaded plain l2; with serial-loaded plain o2
with apple-loaded traced both-l both; cat log/rows.txt
