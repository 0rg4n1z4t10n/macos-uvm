# (again, after a working vm-down) Why our program starts ~30 s after launchd: boot A/B/C, timed from the guest's clock.
#  base:   as before (launchd job only, launchd logs to the serial console)
#  quiet:  boot-arg launchd_log_serial=0
#  early:  quiet + init started from rc.cdrom.sh (recovery's last boot script)
run() {
  name=$1; shift
  "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh" >/dev/null 2>&1
  rm -f vm/uvmrec.cdr; rm -rf vm/fb/*
  env "$@" "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh" > log/up-$name.txt 2>&1
  cp vm/serial.log log/serial-$name.log
  echo "== $name: $(grep -c . vm/serial.log) serial lines"
  grep -a "kernel banner\|launchd  \|uvm init" log/up-$name.txt
  grep -a "UVM-INIT\|UVM-SHELL" vm/serial.log | head -6
  grep -a "hello, launchd\|exiting ondemand\|com.github.uvm.init.*spawned" vm/serial.log | cut -c1-140
}
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
run base BOOT_ARGS="serial=3"
run quiet BOOT_ARGS="serial=3 launchd_log_serial=0"
run early EARLY=1 BOOT_ARGS="serial=3 launchd_log_serial=0"
