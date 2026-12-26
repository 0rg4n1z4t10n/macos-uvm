#!/bin/bash
# measure-list.sh HELPERS [STARTS]: the time to the first command with Apple's list of drivers and with the shorter one, in turns, STARTS (20) each.
# HELPERS is the folder with uvm-boot-test and uvm-start, in the app Contents/Helpers. Each start is in the output, then medians, then one start each that opens windows.
set -uo pipefail
tool=${1:?the folder with uvm-boot-test}/uvm-boot-test starts=${2:-20}
folder=${UVM_CACHE:-$HOME/Library/Caches/macos-uvm-boot-test}
stages="placed_in_memory kernel_entered first_program agent_ready first_command"
out=$(mktemp -d) || exit 1; trap 'rm -rf "$out"' EXIT
"$1/uvm-start" --make-base "$folder" > "$out/base" 2>&1 || { tail -5 "$out/base"; echo "the base couldn't be made"; exit 1; }
grep "list of drivers" "$out/base"
echo "power: $(pmset -g 2>/dev/null | awk '/lowpowermode|powermode/ {printf "%s %s  ", $1, $2}')$(pmset -g batt 2>/dev/null | head -1)"
one() { # LIST SECONDS OPTION...
  local list=$1 seconds=$2; shift 2
  "$tool" boot --cpus 4 --memory 4096 --map-disk --map-kernel --command --root disk --seconds "$seconds" --args "+$list-list" "$@" > "$out/last" 2>&1
  [ "$(grep -c '^list_of_drivers short$' "$out/last")" = "$([ "$list" = short ] && echo 1 || echo 0)" ] || { echo "$list: not the list that was asked for"; grep -m1 list_of_drivers "$out/last"; return 1; }
}
row() { awk -v s="$stages" '$1 == "stage" {t[$2] = $3} END {n = split(s, a, " "); for (i = 1; i <= n; i++) printf " %s", a[i] in t ? t[a[i]] : "-"; print ""}' "$out/last"; }
echo "start list $stages"
for i in $(seq "$starts"); do
  if [ $((i % 2)) = 1 ]; then order="apple short"; else order="short apple"; fi
  for list in $order; do
    one $list 30
    echo "$i $list$(row)" | tee -a "$out/rows"
    awk '$NF == "-" {exit 1}' <(tail -1 "$out/rows") || { echo "-- no answer; the end of its output:"; tail -15 "$out/last"; }
  done
done
median() { sort -n | awk '{v[NR] = $1} END {if (NR) printf " %.1f", NR % 2 ? v[(NR + 1) / 2] : (v[NR / 2] + v[NR / 2 + 1]) / 2; else printf " -"}'; }
for list in apple short; do
  printf 'median %s' $list
  for c in 3 4 5 6 7; do awk -v l=$list -v c=$c '$2 == l && $c != "-" {print $c}' "$out/rows" | median; done
  echo " answered $(awk -v l=$list '$2 == l && $7 != "-"' "$out/rows" | wc -l | tr -d ' ') of $starts"
done
awk '{t[$1, $2] = $7} $1 > n {n = $1} END {for (i = 1; i <= n; i++) if (t[i, "apple"] != "-" && t[i, "short"] != "-") {p++; if (t[i, "short"] < t[i, "apple"]) f++} printf "the shorter list was sooner in %d of %d pairs\n", f, p}' "$out/rows"
for list in apple short; do
  echo "-- windows, $list"
  one $list 120 --screen 1440x900
  grep '^stage ' "$out/last" | awk '{printf "%s %s  ", $2, $3} END {print ""}'
  grep -E '^panic|error|no window' "$out/last" | head -5
done
exit 0
