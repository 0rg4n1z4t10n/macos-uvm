# For the test scripts: check NAME COMMAND... runs one check and prints a line for it; finish ends with how many failed.
# A command that hangs is ended after LIMIT seconds (120).
work=${UVM_WORK:-$(mktemp -d "${TMPDIR:-/tmp}/uvm-layer-test.XXXXXX")}
mkdir -p "$work"; cd "$work" || exit 1
failed=0 passed=0
now() { perl -MTime::HiRes=time -e 'printf "%.2f", time' 2> /dev/null || date +%s; }
check() {
  local name=$1 start end st; shift
  start=$(now)
  perl -e 'alarm shift; exec @ARGV or die "$ARGV[0]: $!\n"' "${LIMIT:-120}" "$@" > "$work/out.txt" 2>&1 < /dev/null; st=$?
  end=$(now)
  if [ $st = 0 ]; then passed=$((passed + 1)); took=$(awk -v a="$start" -v b="$end" 'BEGIN {printf "%.2f", b - a}'); echo "PASS $name $took s: $(tail -1 "$work/out.txt" | cut -c1-160)"
  else failed=$((failed + 1)); echo "FAIL $name status $st"; { if [ "$(wc -l < "$work/out.txt")" -le 60 ]; then cat "$work/out.txt"; else head -40 "$work/out.txt"; echo ...; tail -20 "$work/out.txt"; fi; } | cut -c1-300 | sed 's/^/  | /'; return $st; fi
}
# same NAME EXPECTED COMMAND...: the last line of the output has to be EXPECTED.
same() {
  local name=$1 want=$2; shift 2
  want=$want check "$name" bash -c 'got=$("$@" | tail -1); echo "$got"; [ "$got" = "$want" ]' - "$@"
}
finish() { echo "DONE $passed passed, $failed failed"; [ $failed = 0 ]; }
