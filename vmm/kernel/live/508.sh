# Where the time of the best set goes (most+link): the kernel's own trace, then with the VMM's samples; a Mac was lost at the start of the latter in 505, so it comes late.
# A traced start (both-1 in 497) ended by itself 0.4 s after the kernel's entry. Short starts, traced and not, each stopped after 2 s:
# does it come back, and only with tracing? The VMM's messages are in log/short-*.txt.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
KIND=kt try most+link t; sleep 10; KIND=prof try most+link p
short() {
  local n=$1 d=vm-hfs-short; mkdir -p "$d"; ln -sf "$main/log/short-$n-$2.txt" "$d/vmm.err"; cp kit/boot.kc "$d/"; sed -n 's/.*"volume": "\([^"]*\)".*/media=\1/p' hfs/image.json | head -1 > "$d/boot-uuid"
  if [ "$2" = traced ]; then export UVM_VMM_PROF="$PWD/$d/prof" UVM_VMM_PROF_SLICE_MS=10 BOOT_ARGS="$bootargs $kdebug"; else unset UVM_VMM_PROF BOOT_ARGS; fi
  VMDIR=$d "$B/direct-boot.sh" hfs/disk.img "$d" > /dev/null; sleep 2.2
  if pgrep '^uvm-vmm-core' > /dev/null; then echo "$n $2 ok"; else echo "$n $2 ENDED"; tail -40 "$d/vmm.err"; fi
  "$B/direct-boot.sh" --stop "$d" > /dev/null 2>&1; rm -f "$d/prof"
}
for i in $(seq 12); do short "$i" traced; short "$i" plain; done
