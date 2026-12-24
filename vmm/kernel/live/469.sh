# Our kernel against Apple's (from the debug kit) with the same 79 drivers and the VMM's default settings on both. First what kcboot
# finds in each, then rounds 1 and 2 of 6; the others are scripts 470 and 471, the profiles 473. From here on the VMM creates all
# processors before the first one runs; if macOS doesn't start with that (cpus-1), this script goes back to the old way.
"$GITHUB_WORKSPACE/vmm/kernel/ours.sh" serial || exit 1
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
"$B/vm-down.sh" > /dev/null 2>&1
make -C "$GITHUB_WORKSPACE/vmm/hv" -j"$(sysctl -n hw.ncpu)" > "$main/make.log" 2>&1 || { grep -A3 error "$main/make.log" | head -40; exit 1; }
best image cpus-1; [ -s vm/ready.json ] || export UVM_VMM_LATE_CPUS=1
round 1 apple ours; round 2 apple ours; averages apple ours; "$B/vm-down.sh"
