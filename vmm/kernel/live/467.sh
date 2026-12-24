# Single changes on top of everything that 463 to 466 time (settings.sh says what they are), two rounds; round 3 is script 472.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
make -C "$GITHUB_WORKSPACE/vmm/hv" -j"$(sysctl -n hw.ncpu)" > "$main/make.log" 2>&1 || { grep -A3 error "$main/make.log" | head -40; exit 1; }
quick image fix-log BOOT_ARGS="${quick/=0/=3}" UVM_VMM_FIXUPS=1; grep -a panic vm/serial.log | head -3
round 1 refa nonbuf nodelay now slots fix x2dl
round 2 refa nonbuf nodelay now slots fix x2dl; averages refa nonbuf nodelay now slots fix x2dl
"$B/vm-down.sh"
