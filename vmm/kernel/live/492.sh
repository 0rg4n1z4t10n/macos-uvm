# Our kernel against Apple's (from the debug kit) with the same 79 drivers and the VMM's default settings on both. First what kcboot
# finds in each, then rounds 1 and 2 of 6; the others are scripts 493 and next/11, the profiles next/12.
"$GITHUB_WORKSPACE/vmm/kernel/ours.sh" serial || exit 1
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
round 1 apple ours; round 2 apple ours; averages apple ours; "$B/vm-down.sh"
