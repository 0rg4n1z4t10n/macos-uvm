#!/bin/bash
# The list is up to date, and toggles.h and toggles.awk read the same out of it for every version and for some that aren't in it.
set -euo pipefail
cd "$(dirname "$0")"; d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
python3 ../ci/toggles-table.py --check
cat > "$d/t.c" <<'END'
#define _GNU_SOURCE
#include "toggles.h"
extern char **environ;
int
main(int n, char **v)
{
	(void)n;
	clearenv();
	if (!toggles_set(v[1], v[2], v[3]))
		return 1;
	for (char **e = environ; *e != NULL; e++)
		puts(*e);
	return 0;
}
END
cc -std=gnu11 -Wall -Wextra -Werror -fsanitize=address,undefined -I. -o "$d/t" "$d/t.c"
export ASAN_OPTIONS=detect_leaks=0
versions="$(python3 -c 'import json; print(*sorted({json.loads(l)["version"] for l in open("results.jsonl")}))') 10.7 10.13 26.9 27.0 99"
for v in $versions ""; do for w in start image; do
  cmp -s <("$d/t" toggles.tsv "$v" $w | sort) <(awk -v version="$v" -v when=$w -f toggles.awk toggles.tsv | sort) || { echo "FAIL: $v $w: C and awk differ"; exit 1; }
done; done
is() { got=$(awk -v version="$1" -v when="$2" -f toggles.awk toggles.tsv | sed -n "s/^$3=//p"); [ "$got" = "$4" ] || { echo "FAIL: $1 $3 is '$got', not '$4'"; exit 1; }; }
is 10.9.5 start DISKDEV ahci-hd; is 15.8.5 start DISKDEV virtio-blk; is 99 start DISKDEV virtio-blk
is 10.9.5 start BOOT_ARGS "serial=0 keepsyms=1"; is 26.7.5 start BOOT_ARGS "serial=0 delay_above_gb=1 nbuf=1024 lq_nslots=2"; is "" start UVM_VMM_FAST_IPI 1
is 99 start UVM_VMM_FAST_IPI ""; is 26.7.5 start UVM_VMM_FAST_IPI 1; is 99 start NETKEY com.apple.security.uvm-names-network-interfaces; is 13.0 start NETKEY ""
is 10.9.5 image CACHE_HASHES all; is 26.7.5 image CACHE_HASHES later; is 27.0 image CACHE_HASHES all
echo "PASS: $(echo $versions | wc -w) versions, C and awk alike"
