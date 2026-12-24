# 2 MB pages: this branch's core (UVM_VMM_MEM=superpage) against own-kernel's (UVM_VMM_SUPERPAGES=1), same firmware, three boots each, interleaved.
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
git clone -q --depth 1 -b claude/own-kernel-e8u16e "https://github.com/$GITHUB_REPOSITORY" "$OUT/ownk" && make -C "$OUT/ownk/vmm/hv" -j4 build/uvm-vmm-core > log/ownk-make.txt 2>&1 || { grep -A3 error log/ownk-make.txt | head -20; exit 1; }
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0 FWNAME=BHYVE-min UVM_VMM_RUN_UNTIL=1)
for v in a b c; do
  "$T" sp-mine-$v "${base[@]}" UVM_VMM_MEM=superpage UVM_VMM_MEM_MB=0
  "$T" sp-mine1g-$v "${base[@]}" UVM_VMM_MEM=superpage
  "$T" sp-ownk-$v "${base[@]}" UVM_VMM_SUPERPAGES=1 VMM_CORE="$OUT/ownk/vmm/hv/build/uvm-vmm-core"
  "$T" plain-$v "${base[@]}"
done
