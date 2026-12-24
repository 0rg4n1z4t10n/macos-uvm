# The two causes of the longer wait for the root disk with the memory arguments (profile of script 466): page structs set up 1 GB at a time
# for the first disk driver's contiguous memory (1.4 s), and the AHCI drivers' own buffers. Rounds 1 and 2; 3 and 4 are script 472.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
"$B/vm-down.sh" > /dev/null 2>&1
make -C "$GITHUB_WORKSPACE/vmm/hv" -j"$(sysctl -n hw.ncpu)" > "$main/make.log" 2>&1 || { grep -A3 error "$main/make.log" | head -40; exit 1; }
round 1 refa chunk vblk both; round 2 refa chunk vblk both; averages refa chunk vblk both; "$B/vm-down.sh"
