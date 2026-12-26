# Who ends Firefox: the kernel's guard on message ports, its check of signed pages, or neither. Each time in a VM of its own.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare
run() { inside 'mkdir -p f; echo "<h1>42</h1>" > page.html; $W 60 firefox --headless --no-remote --profile $PWD/f --screenshot $PWD/a.png file://$PWD/page.html; echo "status $?"; ls -la a.png; dmesg | grep -i "firefox\|sign\|guard\|corpse" | cut -c1-300 | tail -12' 90; stop; }
export BOOT_EXTRA
for BOOT_EXTRA in "cs_debug=1" "task_exc_guard_default=0 cs_debug=1"; do echo "=== $BOOT_EXTRA"; serve ff apps basics firefox && run; done
BOOT_EXTRA=; echo "=== code signing on"; export UVM_VMM_AMFI=1; serve ff apps basics firefox && run
