# Sourced by the session's scripts: builds what they need on a new Mac, the VMM each time.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
vmms() { ps -axo stat,pid,command | grep "[u]vm-vmm-core" | grep -v "^Z"; }
none_runs() { for _ in $(seq 50); do [ -n "$(vmms)" ] || return 0; sleep 0.1; done; echo "a VM is still running"; vmms | cut -c1-90; }
if [ ! -f base/disk.img ] || [ "$(cat base/agent.sum 2> /dev/null)" != "$(cat "$W"/vmm/guest/*.[ch] | md5)" ]; then
  cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" && cc -O2 -arch x86_64 -o tool "$W/vmm/kvm/linuxguest/tool.c" &&
    cc -O2 -Wall -arch x86_64 -o poke "$W/vmm/ports/poke.c" || exit 1
  [ -f vm-prep/system-id ] || "$B/get-basesystem.sh"
  rm -rf base; WARMLIST=0 "$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80; [ -f base/boot-uuid ] || { tail -20 mkbase.log; exit 1; }
  VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/direct-boot.sh" base/disk.img vm-prep > /dev/null 2>&1
  cat "$W"/vmm/guest/*.[ch] | md5 > base/agent.sum
fi
M=/private/tmp/s; T=$M/t; P=/private/tmp/poke
# begin TAG: a VM with the folder share, mounted, with an empty t in it.
begin() {
  k=$1; rm -rf share/t; mkdir -p share/t; cp poke share/poke
  SHARES="share=$PWD/share" PORTS=${PORTS:-127.0.0.1:8080:80} boot "$k" "$B/uvm-start" base/disk.img "vm-$k" > "boot-$k.txt" 2>&1; grep ROW "boot-$k.txt"
  [ -s "vm-$k/ready.json" ] || { cat "boot-$k.txt"; tail -20 "vm-$k/vmm.err"; exit 1; }
  guest "$k" "mkdir -p $M; /sbin/mount_virtiofs share $M && cp $M/poke $P"
}
ok() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "BAD  $1: $(printf %s "$2" | tr '\0\n' '0/' | cut -c1-100) (not $(printf %s "$3" | tr '\n' '/' | cut -c1-60))"; fi; }
