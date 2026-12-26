# Why the VM ends right after the network driver's second check is used: the panic on the serial line, and what stands around the added code.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS=System/Library/dyld NETKEY=$KEY KCBOOT=1; down; rm -f vm/boot.kc
if [ -f rec-old.cdr ]; then boot old panic BOOT_ARGS="serial=3 -v"; else image old BOOT_ARGS="serial=3 -v"; fi; grep -a "accept\|no room" vm/vm-up.out
python3 - <<'P'
import mmap
m = mmap.mmap(open("vm/boot.kc", "rb").fileno(), 0, prot=mmap.PROT_READ); i = m.find(b"com.apple.security.uvm-names")
print(hex(i), m[i - 160:i + 64].hex())
P
sleep 6; tail -3 vm/vmm.err; grep -an -i "panic" vm/serial.log | head -3; n=$(grep -an -i "panic" vm/serial.log | head -1 | cut -d: -f1); [ -n "$n" ] && tail -n +"$n" vm/serial.log | head -45 | cut -c1-200 || tail -30 vm/serial.log | cut -c1-200
