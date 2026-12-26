# No serial console again, now that init waits for /dev/cu.serial1; then the same boot with the serial console.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
run() {
  name=$1; shift
  "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh" >/dev/null 2>&1
  rm -f vm/uvmrec.cdr; rm -rf vm/fb/*
  env "$@" BOOT_TIMEOUT=200 "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh" > log/up-$name.txt 2>&1
  cp vm/serial.log log/serial-$name.log
  echo "== $name: $(grep -c . vm/serial.log) serial lines"
  grep -a "UVM-INIT\|UVM-SHELL" vm/serial.log | head -5
  vmsh -t 20 'echo "shell answers at $(( $(date +%s) - $(sysctl -n kern.boottime | awk "{print \$4}" | tr -d ,) )) s after kernel start"; sysctl -n kern.bootargs'
}
run early-noserial EARLY=1 BOOT_ARGS="keepsyms=1"
run early-serial EARLY=1 BOOT_ARGS="serial=3"
run early-noserial-2 EARLY=1 BOOT_ARGS="keepsyms=1"
