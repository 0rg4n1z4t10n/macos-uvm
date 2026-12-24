# Rounds 1 and 2: single changes on top of everything together (settings.sh).
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
"$B/vm-down.sh" > /dev/null 2>&1
make -C "$GITHUB_WORKSPACE/vmm/hv" -j"$(sysctl -n hw.ncpu)" > "$main/make.log" 2>&1 || { grep -A3 error "$main/make.log" | head -40; exit 1; }
try cpus 1
round 21 best early small rtc low; round 22 best early small rtc low; averages best early small rtc low; "$B/vm-down.sh"
