# How many pages the guest uses for the first time up to the first command, for each change alone and together: on GitHub's Macs only fewer pages save time (the host hands
# them out one at a time, whoever asks). Then the time of the ones that weren't timed alone yet.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
pages full kexts+link hash low buf reuse most+link; python3 "$W/vmm/tools/pages.py" "$main"/log/pages-*.txt; grep -h ^PAGES log/rows.txt
TURN=b turns 1 full hash low low256 buf; cat log/rows.txt
