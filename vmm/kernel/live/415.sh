# Direct boot of Apple's own collection (the image's, with all its drivers) against our kernel's: same image, five boots each in turns.
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; VMDIR=$OUT/best/vm "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 > log/make-hv.txt 2>&1 || { grep -B2 -A3 "error" log/make-hv.txt | head -30; exit 1; }
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
[ -w "$main/kc/image.kc" ] || sudo chown "$USER" "$main/kc/image.kc"
direct image apple-log-1 BOOT_ARGS=serial=3; grep -aE "net:|AMFI.*uvm|panic" vm/serial.log | cut -c1-200 | tail -8
[ -s vm/ready.json ] || { tail -c 1500 vm/serial.log; tail -5 vm/vmm.err; exit 1; }
try() { case $1 in apple) direct image "apple-$2" ;; ours) direct serial-loaded "ours-$2" ;; esac; }
turns 5 ours apple
"$B/vm-down.sh"
