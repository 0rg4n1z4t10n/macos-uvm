# Direct kernel entry, step 1: capture what boot.efi hands the kernel, describe it, and start a VM from the capture.
cd "$GITHUB_WORKSPACE" && make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$OUT/make.log" 2>&1 || { grep -A3 error "$OUT/make.log" | head -40; exit 1; }
cd "$OUT"
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
base=(PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W)
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
sudo rm -rf kdump; mkdir kdump; chmod 777 kdump
env REBUILD=1 "${base[@]}" UVM_VMM_KDUMP=$OUT/kdump UVM_VMM_KDUMP_EXIT=1 BOOT_TIMEOUT=60 "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh" > log/kdump-up.txt 2>&1
grep -a uvm-kboot vm/vmm.err; ls -la kdump; du -sh kdump
sudo chmod -R a+r kdump
python3 "$GITHUB_WORKSPACE/vmm/tools/kentry.py" kdump > log/kentry.txt 2>&1; head -60 log/kentry.txt
"$T" kload "${base[@]}" UVM_VMM_KLOAD=$OUT/kdump
grep -a uvm-kboot vm/vmm.err; tail -5 vm/serial.log | cut -c1-160
"$T" pid1-ref "${base[@]}"
