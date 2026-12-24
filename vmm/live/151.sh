# Guest memory: 400 MB of fresh memory written in the booted guest, per backing and run call. Same firmware (BHYVE-min) and OpenCore throughout.
export BOOT_ARGS="serial=3 keepsyms=1"; sudo mdutil -a -i off > /dev/null 2>&1
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 > log/make.txt 2>&1 || { grep -A3 error log/make.txt | head -40; exit 1; }
[ -d "$OUT/ownk" ] || perl -e 'alarm 60; exec @ARGV' git clone -q --depth 1 -b claude/own-kernel-e8u16e "https://github.com/$GITHUB_REPOSITORY" "$OUT/ownk" && make -C "$OUT/ownk/vmm/hv" -j4 build/uvm-vmm-core > log/ownk-make.txt 2>&1 || grep -A3 error log/ownk-make.txt | head -20
export TOUCH=400
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0 FWNAME=BHYVE-min)
"$T" t-plain REBUILD=1 "${base[@]}"
"$T" t-until "${base[@]}" UVM_VMM_RUN_UNTIL=1
"$T" t-prefault "${base[@]}" UVM_VMM_RUN_UNTIL=1 UVM_VMM_MEM=prefault
"$T" t-until-sp1g "${base[@]}" UVM_VMM_RUN_UNTIL=1 UVM_VMM_MEM=superpage UVM_VMM_MEM_MB=1024
"$T" t-until-sp "${base[@]}" UVM_VMM_RUN_UNTIL=1 UVM_VMM_MEM=superpage UVM_VMM_MEM_MB=0
"$T" t-ownk-sp "${base[@]}" UVM_VMM_RUN_UNTIL=1 UVM_VMM_SUPERPAGES=1 VMM_CORE="$OUT/ownk/vmm/hv/build/uvm-vmm-core"
"$T" t-sp "${base[@]}" UVM_VMM_MEM=superpage UVM_VMM_MEM_MB=0
"$T" t-until-sp-nop "${base[@]}" UVM_VMM_RUN_UNTIL=1 UVM_VMM_MEM=superpage UVM_VMM_MEM_MB=0 PAUSE_EXIT=0
"$T" t-until-sp-x "${base[@]}" UVM_VMM_RUN_UNTIL=1 UVM_VMM_MEM=superpage UVM_VMM_MEM_MB=0 VMM_FLAGS=-x
