# Round 1 of 4: the plain start, everything so far with nbuf=1024 and without, single changes on top of that, and all of them (settings.sh).
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
"$B/vm-down.sh" > /dev/null 2>&1
make -C "$GITHUB_WORKSPACE/vmm/hv" -j"$(sysctl -n hw.ncpu)" > "$main/make.log" 2>&1 || { grep -A3 error "$main/make.log" | head -40; exit 1; }
"$K/linux/collection/kcprep_check.sh" "$PWD/xnu" "$GITHUB_WORKSPACE/vmm/hv" "$PWD/kcprep_check" 2>&1 | grep error; "$PWD/kcprep_check" "$main/kc/image.kc" 2>&1 | tail -4
round 1 plain refa new chunk ahci link trim best; averages plain refa new chunk ahci link trim best; "$B/vm-down.sh"
