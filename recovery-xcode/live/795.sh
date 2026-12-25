# 793's profile: what each part of the iPhone's start costs with timers that stay set; 752 has it without.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
[ -f kdkroot.txt ] || "$VMM/kernel/kdk.sh" > kdkroot.txt 2> log/kdk.txt; . ./kdkroot.txt; sudo chown "$(id -u)" prof; t=$(cat iphone-at.txt)
for w in "10 60" "60 120" "120 240"; do set -- $w; python3 "$VMM/tools/kprof.py" prof --kdk "$KDKROOT" --slice 20 --from $((t + $1)) --to $((t + $2)) --top 45 > "log/kprof795-$1.txt" 2>&1 & done; wait
for f in log/kprof795-*; do grep "== .* to " $f; sed -n '/^-- self/,/^$/p' $f | head -8; grep -E "timer count|first touch, write|EPT viol" $f; done
