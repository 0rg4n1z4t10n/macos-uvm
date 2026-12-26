# No serial console, verbose kernel log on the screen: where does it stall?
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh" >/dev/null 2>&1
rm -f vm/uvmrec.cdr; rm -rf vm/fb/*
EARLY=1 BOOT_ARGS="-v keepsyms=1" BOOT_TIMEOUT=150 "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh" > log/up-noserial-v.txt 2>&1
cat log/up-noserial-v.txt | tail -8
for t in 060 090 120 150; do [ -f vm/fb/fb-$t.ppm ] && sips -s format png vm/fb/fb-$t.ppm --out log/v-$t.png >/dev/null 2>&1; done
grep -a "UVM-" vm/serial.log | head
