# Sourced. stopvmm CORE PID: power the VM off with SIGQUIT (the core suspends
# the VM, kicking vCPUs out of hv_vcpu_run) and wait at most 20 s. Never
# SIGKILL: a process with vCPUs inside hv_vcpu_run can become unkillable
# and hang the runner. SIGTERM is the guest's ACPI power button. One look by pgrep has missed a running VMM, so PID has to be gone too.
# seen PGREP-ARGUMENTS: whether any of three looks, 0.2 s apart, finds the process, since one alone can miss it.
seen() {
  local i
  for i in 1 2 3; do pgrep "$@" > /dev/null && return 0; [ "$i" = 3 ] || sleep 0.2; done
  return 1
}
vm_ended() {
  case $(ps -o stat= -o command= -p "${2:-0}" 2>/dev/null) in ''|Z*) ;; *"${1##*/}"*) return 1 ;; esac
  ! seen -f "$1"
}
stopvmm() {
  pkill -QUIT -f "$1" 2>/dev/null || sudo -n pkill -QUIT -f "$1" 2>/dev/null
  for _ in $(seq 20); do vm_ended "$1" "$2" && { wait "$2" 2>/dev/null; return 0; }; sleep 1; done
  echo "uvm-vmm still running 20 s after SIGQUIT:"; ps -o pid,stat,time,command -p "$(pgrep -f "$1" | tr '\n' ',' | sed 's/,$//')" 2>/dev/null
  return 1
}

# onevm: wait up to 30 s until no VM runs on this Mac, and fail if one still does.
# Two at once are what GitHub's Intel Macs survive least (docs/what-runs-where.md).
onevm() {
  local names='^(uvm-vmm-core|qemu-system|VBoxHeadless|hvbench|hvstress)'
  for _ in $(seq 30); do seen "$names" || return 0; sleep 1; done
  echo "another VM is still running, not starting a second one: $(pgrep -l "$names" | tr '\n' ' ')"
  return 1
}
