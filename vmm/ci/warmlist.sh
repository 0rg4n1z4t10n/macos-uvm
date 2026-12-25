#!/bin/bash
# The list of what process 1 reads ahead (guest/pid1.c): warmlist.sh BASE LIST.txt
# Where name lookups load libnetwork (no /usr/local/uvm/changed), the list has a second part with what the first of them reads.
# Starts BASE (a folder from mkbase.sh, or from hostbase.sh map, whose library cache is the host's) once without a list and asks which parts of the system's files the first command
# and all before it used: what the kernel only read ahead would cost memory for nothing. The parts depend on the build
# of macOS and on the libraries our programs use, so make the list again for a new build, and when process 1 or the agent
# uses more of the system. An old list only costs time. NET=1 (needs sudo) has the network's programs in it too.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) base=$(cd "$1" && pwd)
mkdir -p "$(dirname "$2")"; list=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
vm=$(mktemp -d /tmp/warm.XXXXXX) tools=$here/../guest/build
stop() { "$here/direct-boot.sh" --stop "$vm" > /dev/null 2>&1 || true; rm -rf "$vm"; }
trap stop EXIT
g() { ${NET:+sudo} python3 "$here/uvmctl.py" --vsock "$vm" "$@"; }
mkdir -p "$vm/vsock"; g wait-ready --timeout 100 > "$vm/ready.json" & w=$!
for _ in $(seq 60); do [ -S "$vm/vsock/00000002.00001b9f" ] && break; sleep 0.05; done
BOOT_ARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1 uvm.warm=0" "$here/direct-boot.sh" "$(ls "$base"/disk.*)" "$vm" > /dev/null
wait $w
g exec --timeout 60 -- /bin/sh -c true
g put "$tools/resident" /tmp/resident; g exec -- /bin/chmod 755 /tmp/resident
cache=/System/Library/dyld/dyld_shared_cache_x86_64 more=01 args=()
grep -qs '"files": "recovery"' "$base/image.json" || { cache+=h; more="01 02 03 04 05 06"; }
ask() { # NAME FILE...
  local n=$1 f part; shift
  for f; do
    part=$vm/$(basename "$f").$n
    g exec --timeout 60 -- /tmp/resident -u "$f" > "$part" 2> /dev/null; [ ! -s "$part" ] || args+=("$f=$part")
  done
}
ask first /usr/lib/dyld /usr/local/uvm/uvm-init $cache $(printf "$cache.%s " $more) /usr/local/uvm/uvm-net /bin/sh /bin/bash
if ! g exec --timeout 60 -- /bin/sh -c '[ -f /usr/local/uvm/changed ]'; then
  g exec --timeout 60 -- /usr/local/uvm/lookup first.localhost > /dev/null
  args+=("!"); ask later $cache $(printf "$cache.%s " $more)
fi
python3 "$here/warm.py" "${args[@]}" > "$vm/list"; grep -q dyld_shared_cache "$vm/list"
cp "$vm/list" "$list"; echo "$list: $(awk '!/^[\/?!]/ {s += $2} END {printf "%.1f MB in %d parts", s / 1024, NR}' "$list")"
