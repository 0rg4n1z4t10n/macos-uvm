# Does the way we build explain any of the difference to Apple's kernel? Ours built with link-time optimization, as Apple's releases
# are, against ours as it is and Apple's: three rounds, same 79 drivers, the VMM's default settings.
. ./kdkroot.txt; export KDKROOT WORK=$OUT/xnu-work APPLE_CORECRYPTO=1; K="$GITHUB_WORKSPACE/vmm/kernel"
VMDIR=$OUT/best/vm "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh" > /dev/null 2>&1
BUILD_LTO=1 VARIANT=serial PATCHES=$(echo "$K"/patches/0001-*.patch "$K"/patches/0002-*.patch) "$K/build-xnu.sh" > kernel-lto.txt 2> log/xnu-build-lto.txt || { tail -30 log/xnu-build-lto.txt | cut -c1-300; exit 1; }
"$K/mkkc.sh" "$(sed -n 's/^KERNEL=\([^ ]*\).*/\1/p' kernel-lto.txt)" "$K/sets/loaded.txt" kc/lto-loaded.kc > log/mkkc-lto.txt 2>&1 || { tail -20 log/mkkc-lto.txt | cut -c1-300; exit 1; }
. "$K/direct.sh"; . "$K/settings.sh"
for r in 11 12 13; do round $r apple ours lto; done; averages apple ours lto
"$B/vm-down.sh"
