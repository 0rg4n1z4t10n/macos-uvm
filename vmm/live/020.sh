# Early start with and without the serial console (kernel + launchd log to the screen instead,
# our shell on /dev/cu.serial1). Two boots of each, timed from the guest's clock.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
run() {
  name=$1; shift
  "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh" >/dev/null 2>&1
  rm -f vm/uvmrec.cdr; rm -rf vm/fb/*
  env "$@" "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh" > log/up-$name.txt 2>&1
  cp vm/serial.log log/serial-$name.log
  echo "== $name: $(grep -c . vm/serial.log) serial lines"
  grep -a "UVM-INIT\|UVM-SHELL" vm/serial.log | head -4
  vmsh 'echo "shell answers at $(( $(date +%s) - $(sysctl -n kern.boottime | awk "{print \$4}" | tr -d ,) )) s after kernel start"; sysctl -n kern.bootargs'
}
run early-serial EARLY=1 BOOT_ARGS="serial=3"
run early-noserial EARLY=1 BOOT_ARGS="keepsyms=1"
run early-serial-2 EARLY=1 BOOT_ARGS="serial=3"
run early-noserial-2 EARLY=1 BOOT_ARGS="keepsyms=1"
f=$(ls vm/fb/*.ppm | sort | tail -1); sips -s format png "$f" --out log/screen-noserial.png >/dev/null 2>&1; sips -Z 960 log/screen-noserial.png >/dev/null
