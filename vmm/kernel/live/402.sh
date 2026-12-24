# The direct boot with our kernel against the best firmware path with Apple's: same image, process 1 and agent, serial=0. Five boots each, in turns.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
"$B/vm-down.sh"
[ -s rec-dyld.cdr ] || ln -f vm/uvmrec.cdr rec-dyld.cdr
[ -s "$main/kc/boot-uuid" ] || "$K/kc.sh" get rec-dyld.cdr "$main/kc/image.kc"
ls -la "$main/kc" ./*.cdr; cat "$main/kc/boot-uuid"
firmware warm-1 BOOT_ARGS=serial=3
[ -s vm/ready.json ] || { tail -40 vm/serial.log | cut -c1-200; cat vm/ready.err; ls -la vm/vsock; exit 1; }
direct serial-loaded warm-2 BOOT_ARGS=serial=3
[ -s vm/ready.json ] || { tail -40 vm/serial.log | cut -c1-200; cat vm/ready.err; }
try() { case $1 in firmware) firmware "firmware-$2" ;; direct) direct serial-loaded "direct-$2" ;; esac; }
turns 5 firmware direct
"$B/vm-down.sh"
