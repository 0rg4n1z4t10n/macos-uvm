# Sourced. stopvmm CORE PID: power the VM off with SIGQUIT (the core suspends
# the VM, kicking vCPUs out of hv_vcpu_run) and wait at most 20 s. Never
# SIGKILL: a process with vCPUs inside hv_vcpu_run can become unkillable
# and hang the runner. SIGTERM is the guest's ACPI power button.
stopvmm() {
  pkill -QUIT -f "$1" 2>/dev/null || sudo -n pkill -QUIT -f "$1" 2>/dev/null
  for _ in $(seq 20); do pgrep -f "$1" >/dev/null || { wait "$2" 2>/dev/null; return 0; }; sleep 1; done
  echo "uvm-vmm still running 20 s after SIGQUIT:"; ps -o pid,stat,time,command -p "$(pgrep -f "$1" | tr '\n' ',' | sed 's/,$//')" 2>/dev/null
  return 1
}
