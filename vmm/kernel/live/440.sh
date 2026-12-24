# Direct boot: our kernel, Apple's own collection as it is in the image (shipped), and Apple's kernel with the 79 drivers that recovery
# loads (chosen). Same image, five boots each in turns, after one of Apple's with messages.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
[ -w "$main/kc/image.kc" ] || sudo chown "$USER" "$main/kc/image.kc"
direct image log-1 BOOT_ARGS=serial=3; grep -aE "net:|AMFI.*uvm|panic" vm/serial.log | cut -c1-200 | tail -8
[ -s vm/ready.json ] || { tail -c 1500 vm/serial.log; tail -5 vm/vmm.err; }
try() { case $1 in ours) direct serial-loaded "ours-$2" ;; shipped) direct image "shipped-$2" ;; chosen) direct apple-loaded "chosen-$2" ;; esac; }
turns 5 ours shipped chosen
"$B/vm-down.sh"
