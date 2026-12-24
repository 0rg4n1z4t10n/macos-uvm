# pmap_init's zeroing taken out of Apple's shipped kernel, in the loaded copy only: is the place there, and what does it save? The
# image's own collection, five boots each in turns, after one with messages. At the end 1 GB filled and read back.
make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 > log/make-hv.txt 2>&1 || { grep -B2 -A3 "error" log/make-hv.txt | head -30; exit 1; }
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
direct image fresh-log-1 BOOT_ARGS=serial=3 UVM_VMM_FRESH_MEMORY=1; grep -a "kcboot: " vm/vmm.err
[ -s vm/ready.json ] || { tail -c 1500 vm/serial.log; tail -5 vm/vmm.err; exit 1; }
grep -aq "taken out" vm/vmm.err || { "$B/vm-down.sh"; python3 "$K/zeroing.py" "$main/kc/image.kc" "$main/kc/apple-loaded.kc"; exit; }
try() { case $1 in zeroed) direct image "zeroed-$2" ;; fresh) direct image "fresh-$2" UVM_VMM_FRESH_MEMORY=1 ;; esac; }
turns 5 zeroed fresh
"$K/memtest.sh"
"$B/vm-down.sh"
