# The VMM's helpers, recovery's files, and the disks as maps of this Mac's files.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
DEMAND=1 "$T/mkmap.sh" all cache jobs files; ls all.jobs | head -3
