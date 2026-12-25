# The VMM's helpers, recovery's files, and the disks as maps of this Mac's files.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
grep -q VTBLK_F_RO "$VMM/hv/src/lib/pci_virtio_block.c" || git -C "$VMM/.." apply "$X/readonly-disks.patch" && git -C "$VMM/.." apply "$X/reads-side-by-side.patch"; make -C "$VMM/hv" > make.log 2>&1 || tail make.log
make -s -C "$VMM/guest" > guest.log 2>&1 || tail guest.log; make -s -C "$VMM/hostbase"
"$T/recovery.sh"
"$T/mkmap.sh" plain
"$T/mkmap.sh" cache cache
DEMAND=1 "$T/mkmap.sh" all cache jobs files; cp all.jobs/jobs.txt log/
x=$(readlink -f /Applications/Xcode.app)/Contents/Developer; find "$x"/{Toolchains,Platforms/{iPhoneOS,iPhoneSimulator,MacOSX}.platform} -type d -print0 | xargs -0 -n 40 -P 32 ls -ln > /dev/null
"$T/mkmap.sh" xcode xcode
awk -F'\t' '$1 == "tree" || $1 == "file" {print $2}' all/extra | grep -v "$OUT\|dyld\|recovery" | tr '\n' '\0' | xargs -0 du -skA 2> /dev/null | sort -rn | head -12
