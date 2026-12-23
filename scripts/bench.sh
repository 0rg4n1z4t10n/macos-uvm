#!/bin/bash
# Measures start and build times on a real Mac. Usage: scripts/bench.sh IMAGE [RUNS]
# Prints one line per measurement and a summary; nothing is left behind.
set -euo pipefail
IMAGE="${1:?usage: bench.sh IMAGE [RUNS]}"
RUNS="${2:-5}"
UVM="${UVM:-uvm}"
now() { perl -MTime::HiRes=time -e 'printf "%.3f\n", time'; }
elapsed() { perl -e "printf \"%.2f\", $2 - $1"; }

echo "host: $(sw_vers -productVersion) ($(sw_vers -buildVersion)), $(sysctl -n machdep.cpu.brand_string), $(($(sysctl -n hw.memsize) / 1073741824)) GB"
$UVM pull -q "$IMAGE" 2>/dev/null || true
$UVM images

echo
echo "== cold start to agent ready, then a trivial command ($RUNS runs) =="
for i in $(seq "$RUNS"); do
  t0=$(now)
  $UVM run --rm --timing --name "bench-$$-$i" "$IMAGE" -- /usr/bin/true 2>&1 | grep '^timing:' || true
  t1=$(now)
  echo "run $i: $(elapsed "$t0" "$t1") s end to end"
done

echo
echo "== boot time vs memory and CPUs =="
for mem in 2G 4G 8G; do
  for cpus in 2 4; do
    line=$($UVM run --rm --timing --memory "$mem" --cpus "$cpus" "$IMAGE" -- /usr/bin/true 2>&1 | grep '^boot timeline' || echo "failed")
    echo "memory $mem, cpus $cpus: $line"
  done
done

echo
echo "== what the guest runs at boot (processes, launchd jobs) =="
$UVM run --rm "$IMAGE" -- /bin/sh -c 'echo "processes: $(ps ax | wc -l)"; echo "launchd jobs: $(launchctl list | wc -l)"; csrutil status; log show --last boot --style compact 2>/dev/null | grep -E "kernel|launchd" | head -5' || true

echo
echo "== boot while another VM runs =="
OTHER=$($UVM run -d "$IMAGE")
$UVM run --rm --timing "$IMAGE" -- /usr/bin/true 2>&1 | grep -E '^(timing|boot timeline)' || true
echo
echo "== stop: clean shutdown vs forced (sync first) =="
t0=$(now); $UVM stop "$OTHER"; t1=$(now); echo "clean shutdown: $(elapsed "$t0" "$t1") s"
$UVM rm -f "$OTHER"
OTHER=$($UVM run -d "$IMAGE")
t0=$(now); $UVM exec --user root "$OTHER" -- /bin/sync; $UVM stop --force "$OTHER"; t1=$(now); echo "sync + forced stop: $(elapsed "$t0" "$t1") s"
$UVM rm -f "$OTHER"

echo
echo "== start with a shared directory =="
SHARE=$(mktemp -d); echo hello > "$SHARE/file"
t0=$(now)
$UVM run --rm --timing -v "$SHARE:bench:ro" "$IMAGE" -- /bin/cat "/Volumes/My Shared Files/bench/file" 2>&1 | grep -E '^timing:|hello' || echo "share not visible"
t1=$(now); echo "with share: $(elapsed "$t0" "$t1") s"
rm -rf "$SHARE"

echo
echo "== two VMs at once =="
t0=$(now)
A=$($UVM run -d "$IMAGE"); B=$($UVM run -d "$IMAGE")
t1=$(now); echo "both up: $(elapsed "$t0" "$t1") s"
$UVM ls
if $UVM run --rm "$IMAGE" -- /usr/bin/true 2>/dev/null; then echo "third VM started (unexpected)"; else echo "third VM refused with exit $? (expected 75)"; fi
$UVM rm -f "$A" "$B"

echo
echo "== no-op build (everything cached) =="
DIR=$(mktemp -d)
printf 'from: %s\nprovision:\n  - run: echo bench > /tmp/bench\n' "$IMAGE" > "$DIR/uvm.yaml"
t0=$(now); $UVM build -t "bench/cache-test:$$" "$DIR" >/dev/null 2>&1; t1=$(now)
echo "first build (one step): $(elapsed "$t0" "$t1") s"
t0=$(now); $UVM build -t "bench/cache-test:$$" "$DIR" >/dev/null 2>&1; t1=$(now)
echo "cached rebuild: $(elapsed "$t0" "$t1") s"
$UVM rmi "bench/cache-test:$$"
rm -rf "$DIR"

echo
echo "== clone cost =="
du -sh "$HOME/Library/Application Support/macos-uvm/images" 2>/dev/null || true
