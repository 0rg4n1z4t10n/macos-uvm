# The same kernel with the open replacements for Apple's corecrypto headers: compare the objects, then boot it in turns with the first.
. ./kdkroot.txt; export KDKROOT WORK=$OUT/xnu-work; K="$GITHUB_WORKSPACE/vmm/kernel"
CC=$(xcrun -f clang) JOBS=4 "$K/linux/open/corecrypto/check.sh" "$WORK/variants/patched/xnu" "$WORK/variants/patched/obj-lto0" 2>&1 | tail -30 | cut -c1-300
VARIANT=open PATCHES=$(echo "$K"/patches/0001-*.patch "$K"/patches/0002-*.patch) "$K/build-xnu.sh" kernel check > kernel-open.txt 2> log/xnu-build-open.txt || { tail -30 log/xnu-build-open.txt | cut -c1-300; exit 1; }
"$K/mkkc.sh" "$(sed -n 's/^KERNEL=\([^ ]*\).*/\1/p' kernel-open.txt)" "$K/sets/loaded.txt" kc/open-loaded.kc > log/mkkc-open.txt 2>&1; ls -la kc/*.kc
. "$K/direct.sh"
try() { case $1 in ref) direct serial-loaded "refo-$2" ;; open) direct open-loaded "open-$2" ;; esac; }
turns 2 ref open
"$B/vm-down.sh"
