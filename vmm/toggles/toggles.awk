# awk -v version=15.8.5 -v when=start -f toggles.awk toggles.tsv: what a macOS version starts with, as NAME=VALUE lines. The rules are those of toggles.h.
function order(a, b,    x, y, i) {
  split(a, x, "."); split(b, y, ".")
  for (i = 1; i <= 4; i++) if (x[i] + 0 != y[i] + 0) return x[i] + 0 < y[i] + 0 ? -1 : 1
  return 0
}
function within(spans, goes_on,    n, all, i, ends, high) {
  if (spans == "-") return 0
  n = split(spans, all, ",")
  for (i = 1; i <= n; i++) {
    high = split(all[i], ends, "-") > 1 ? ends[2] : ends[1]
    if (order(version, ends[1]) >= 0 && (order(version, high) <= 0 || (goes_on && order(high, newest) == 0))) return 1
  }
  return 0
}
BEGIN { FS = "\t" }
$1 == "#NEWEST" { newest = $2; if (version == "") version = newest }
/^#/ || $3 != when { next }
{
  on = within($7, $2 != "speed" || split(version, v, ".") && split(newest, w, ".") && v[1] == w[1]); value = on ? $5 : $6; if (value == "-") value = ""
  if (!($4 in is)) { names[++n] = $4; is[$4] = value }
  else if ($4 == "UVM_VMM_SET" || $4 == "BOOT_ARGS") is[$4] = is[$4] (is[$4] != "" && value != "" ? ($4 == "BOOT_ARGS" ? " " : ",") : "") value
  else if (on) is[$4] = value
}
END { for (i = 1; i <= n; i++) print names[i] "=" is[names[i]] }
