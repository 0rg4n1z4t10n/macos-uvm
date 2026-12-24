# Sourced by live scripts: boots of recovery with our process 1, agent and an unpacked library cache (image.sh), in $OUT/best.
# direct KC TAG [VAR=VALUE]...: our own start of collection kc/KC.kc, serial=0. firmware TAG ...: BHYVE-min, OpenCore, boot.efi.
# Both paths let our own network program name the card (vmm/guest/README.md): direct needs it done by netkey.py, once a collection.
# turns N NAME...: N rounds of the function try NAME ROUND, every round starting one name further (two names take turns), then the averages.
main=$OUT K=$GITHUB_WORKSPACE/vmm/kernel
export LOGDIR=$main/log OUT=$main/best; mkdir -p "$OUT/vm"; ln -sfn "$LOGDIR" "$OUT/log"; cd "$OUT" || exit 1
[ -f rec-dyld.cdr ] && ls "$main"/kc/*.kc > /dev/null 2>&1 || { echo "no image or no collection: the setup script has to run first"; exit 1; }
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
rows=$main/log/rows.txt key=com.apple.security.uvm-names-network-interfaces
named() { grep -aq "$key" "$main/kc/$1.kc" || python3 "$GITHUB_WORKSPACE/vmm/guest/netkey.py" "$main/kc/$1.kc" $key; }
network() {
  rm -f vm/ready.json vm/t0; until [ -s vm/ready.json ]; do sleep 0.02; done
  uc exec --timeout 45 -- /bin/sh -c '/usr/local/uvm/lookup -t github.com & until [ -s /var/run/uvm-net.txt ]; do sleep 0.02; done; echo address; wait' 2>/dev/null | python3 -c '
import sys, time
t0, tag, got = 0, sys.argv[1], {}
for l in iter(sys.stdin.readline, ""): got[l.split()[0] if l.strip() else ""] = time.time()
t0 = float(open("vm/t0").read())
print("NET %-14s %s" % (tag, " ".join("%s %.2f" % (k, got[k] - t0) if k in got else k + " -" for k in ("address", "lookup", "answer"))))' "$1"
}
row() {
  "$B/vm-down.sh" > /dev/null 2>&1; network "$3" > vm/net.row & local n=$!; sleep 0.2
  "$@" 2>&1 | grep -v "Terminated\|sleep 0.0\|uvmctl.py\|^done" | tee -a "$rows"
  if [ -s vm/ready.json ]; then wait $n; tee -a "$rows" < vm/net.row; else kill $n; echo "not ready: $(wc -c < vm/serial.log) bytes of serial output"; cp vm/vmm.err "$LOGDIR/vmm-$3.txt"; grep "last rip" vm/vmm.err | tail -4 | cut -c1-200; hang "$3"; fi
}
# When the kernel's start reached a point: variables that are set at one place each.
steps=pmap_initialized,gIOCatalogue,kernelcache_uuid_valid,real_ncpus,kernproc,nbuf_headers,rootvp,rootvnode
steps() { grep "^kcboot: " vm/vmm.err | grep -v "collection at" | cut -c9-90 | tr '\n' ';'; echo; grep "^watch" vm/vmm.err > "$LOGDIR/steps-$1.txt"; awk '/no symbol/ {next} {printf "%s %s %s | ", $2, $3, $4} END {print ""}' "$LOGDIR/steps-$1.txt" | cut -c1-900
  grep -a "mark " vm/vmm.err | tr -d '\r' > "$LOGDIR/marks-$1.txt"; awk '{gsub("[(+)]", " "); if ($5 > 8000) {n = $0; sub(/.* us */, "", n); printf "%s %d, ", n, $5 / 1000}; t = $3} END {printf "%d ms in the VMM before the kernel\n", t / 1000}' "$LOGDIR/marks-$1.txt"; }
# What the kernel of a boot that hung last said, from the VMM's copy of its memory.
hang() {
  [ -s mdump/mem ] || return
  sudo chown -R "$USER" mdump
  python3 "$K/panic.py" mdump/mem vm/boot.kc $(grep -oE "last rip=0x[0-9a-f]+" vm/vmm.err | cut -d= -f2 | sort -u) > "$LOGDIR/panic-$1.txt" 2>&1; head -90 "$LOGDIR/panic-$1.txt" | cut -c1-420
  python3 "$K/msgbuf.py" mdump/mem > "$LOGDIR/hang-$1.txt"; tail -15 "$LOGDIR/hang-$1.txt" | cut -c1-200; ls -la mdump; sudo rm -rf "$PWD/mdump"
}
direct() {
  local kc=$1 tag=$2; shift 2
  "$B/vm-down.sh" > /dev/null 2>&1; named "$kc"; cp "$main/kc/$kc.kc" vm/boot.kc && cp "$main/kc/boot-uuid" vm/boot-uuid && row boot dyld "$tag" KCBOOT=1 OCDEV=virtio-blk BOOT_ARGS=serial=0 BOOT_TIMEOUT=55 UVM_VMM_MEMDUMP="45,$PWD/mdump" UVM_VMM_WATCH=$steps UVM_VMM_MARKS=1 "$@"; steps "$tag"
}
firmware() { local tag=$1; shift; row boot dyld "$tag" BOOT_ARGS=serial=0 FW="$main/bins" OSXKVM="$main/bins/oc" FWNAME=BHYVE-min OC_FLAGS="--own-net-entitlement $key" "$@"; }
# round R NAME...: one such round, for scripts that share the rounds; averages NAME... at the end.
quick="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"
quick() { local kc=$1 tag=$2; shift 2; direct "$kc" "$tag" BOOT_ARGS="$quick" UVM_VMM_FRESH_MEMORY=1 UVM_VMM_PAGES_LATER=5000 "$@"; }
round() { local r=$1 i; shift; local names=("$@"); for ((i = 0; i < $#; i++)); do try "${names[(i + r) % $#]}" "$r"; done; }
averages() { python3 "$K/rows.py" "$rows" "$@"; python3 "$K/steps.py" "$LOGDIR" "$@" < "$rows"; }
turns() {
  local n=$1 r i; shift; local names=("$@")
  for ((r = 0; r < n; r++)); do for ((i = 0; i < $#; i++)); do try "${names[$# == 2 ? i : (i + r) % $#]}" $((r + 1)); done; done
  averages "$@"
}
