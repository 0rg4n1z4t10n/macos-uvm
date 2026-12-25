#!/bin/bash
# The benchmark on Linux, without a Mac or a VM: the plan and its table with made-up starts, then run.sh itself with
# the real direct-boot.sh, lib.sh and uvmctl.py around standin/'s VMM, images and firmware start.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd) root=$(cd "$(dirname "$0")/../.." && pwd)
dir=$(mktemp -d /tmp/bench.XXXX)
trap 'cd /; rm -rf "$dir"' EXIT
bad=0
check() { local what=$1; shift; if "$@"; then echo "ok   $what"; else echo "FAIL $what"; bad=1; fi; }
printf 'set=test\nrounds=6\nrepeats=3\nparallel=2\n' > "$dir/start"
export BENCH_START=$dir/start

check "the plan, the settings and the table" python3 "$here/test_bench.py" -q

export GITHUB_WORKSPACE=$root GITHUB_RUN_ID=7 GITHUB_TOKEN=secret-token BENCH_URL=$dir/logs.git
git init -q --bare "$BENCH_URL"; git init -q "$dir/got"
fetch() { (cd "$dir/got" && "$here/fetch.sh" "file://$BENCH_URL"); }
check "no results yet" fetch
left() { fetch; python3 "$here/bench.py" plan "git:$dir/got" | python3 -c 'import json, sys; print(*json.load(sys.stdin)["blocks"])'; }
bins=bins-$(git -C "$root" rev-parse HEAD:vmm/firmware | cut -c1-12)-$(git -C "$root" rev-parse HEAD:vmm/opencore | cut -c1-12)
block() { mkdir -p "$dir/$1"; echo "$bins" > "$dir/$1/bins.name"; OUT=$dir/$1 GITHUB_REPOSITORY=none/none "$here/run.sh" "$1" > "$dir/$1.txt" 2>&1; }

block add1-3; check "firmware starts and direct ones on one Mac" [ "$(grep -cE '^START [0-7] \S+ [0-9.]+ [0-9.]+ ' "$dir/add1-3/log/bench.txt")" = 8 ]
check "the first direct start has none of the later kernel setup" bash -c "cat '$dir'/add1-3/log/vmm-*-add-direct.err | grep '^standin' | grep -vqE 'KEXTS|LINKEDIT|LOWMEM|READ_NOW|PAGES_LATER'"
block off1s1; check "a block without firmware starts" grep -q '^DONE' "$dir/off1s1/log/bench.txt"
grep -q '^DONE' "$dir/off1s1/log/bench.txt" || tail -30 "$dir/off1s1.txt"
check "its eight starts all answered" [ "$(grep -cE '^START [0-7] \S+ [0-9.]+ [0-9.]+ [0-9.]+ [0-9.]+$' "$dir/off1s1/log/bench.txt")" = 8 ]
standin() { grep -h '^standin' "$dir/off1s1/log/vmm-$1.err"; }
check "serial off reaches the kernel" [ "$(standin 2-off-serial | grep -c 'serial=3 delay')" = 1 ]
check "the driver list off reaches the VMM" [ "$(standin 6-off-trim | grep -c ' TRIM=0')" = 1 ]
check "the reference has every piece" [ "$(standin 1-ref-finished | grep -vE 'VMNET_WAIT|UNALIGNED|IOAPIC_ALWAYS|SMC_LATE|LATE_CPUS|TIMER_|ROTATING' | grep -c 'blind virtio-blk hfs serial=0 delay_above_gb=1 nbuf=1024 lq_nslots=2 named 4 4G .*BOOT_FLAGS=0x49.*CLOCK_LATER=1.*FAST_IPI=1.*FRESH_MEMORY=1.*FRESH_PANIC=1.*KEEP_KLD=1.*KEXTS=.*product.txt.*LINKEDIT=0.*LOWMEM=512.*PAGES_LATER=5000.*PAGES_PRIORITY=20.*PAGE_CHUNK=1.*READ_NOW=128.*SET=vm_page.*TRIM=1.*WHOLE_NEST=1')" = 1 ]
check "nothing of a VM is left" [ -z "$(ls -d "$dir"/off1s1/vm-* 2> /dev/null)" ]
check "the token isn't in the output" bash -c "! grep -rq secret-token '$dir/off1s1' '$dir/off1s1.txt'"
check "the block isn't asked for again" bash -c "! grep -qw off1s1 <<< '$(left)'"

setsid bash -c "OUT=$dir/off1s5 GITHUB_REPOSITORY=none/none '$here/run.sh' off1s5" > "$dir/lost.txt" 2>&1 &
mkdir -p "$dir/off1s5"
for _ in $(seq 100); do [ "$(grep -c '^START' "$dir/off1s5/log/bench.txt" 2> /dev/null)" -ge 3 ] 2> /dev/null && break; sleep 0.3; done
sleep 0.5; kill -9 -- -$!;  pkill -QUIT -f standin/uvm-vmm-core || sudo -n pkill -QUIT -f standin/uvm-vmm-core; wait 2> /dev/null
fetch
check "a lost Mac's starts are kept" [ "$(git -C "$dir/got" show refs/bench/7-test-off1s5:bench.txt | grep -c '^START')" -ge 2 ]
check "and its block is asked for again" grep -qw off1s5 <<< "$(left)"
rm -rf "$dir/off1s5"; block off1s5
check "the second try finishes it" bash -c "! grep -qw off1s5 <<< '$(left)'"
block off1s3
check "the VMM's own switches reach it" [ "$(cat "$dir"/off1s3/log/vmm-*.err | grep -cE 'TIMER_SIGNAL=always|MEM_UNALIGNED=1|VMNET_WAIT=1|IOAPIC_ALWAYS=1.*SMC_LATE=1|standin: screen')" = 5 ]
block off1s7
check "the cuts turned off and what isn't in the set yet reach the VMM" [ "$(cat "$dir"/off1s7/log/vmm-[1-9]*-off-cuts.err | grep '^standin' | grep ' nbuf=2048 ' | grep -vc 'CLOCK_LATER\|KEEP_KLD\|FRESH_PANIC\|WHOLE_NEST')" = 1 ] && [ "$(cat "$dir"/off1s7/log/vmm-[1-9]*.err | grep -c 'READY=1')" = 1 ]
check "the kept kernel is made by a start that doesn't count" bash -c "grep -q ROW '$dir'/off1s7/log/make-*-try-ready.txt && ! grep -q make '$dir/off1s7/log/bench.txt'"
check "2 GB and 2 processors reach the VMM" [ "$(cat "$dir"/off1s5/log/vmm-*.err | grep -cE ' (4 2G|2 4G) ')" = 2 ]

python3 "$here/bench.py" table "git:$dir/got" > "$dir/table.md"
check "the table reads the branches" grep -qE '\| 6 \| Silent serial line \| \+?-?0\.[0-9]+' "$dir/table.md"
exit $bad
