# uvm-vmm (Intel): our VMM on Hypervisor.framework

Starting point: [hyperkit](https://github.com/moby/hyperkit) at commit
3cb0d5475244761c61e6fd4a562702c26b46f846 (itself xhyve, a port of FreeBSD's bhyve
to Hypervisor.framework). BSD licensed; see `LICENSE.hyperkit` and each file's
header. Removed: the OCaml qcow backend, vpnkit networking and virtio-9p.

Goal: boot x86_64 macOS (≤ macOS 26) through UEFI + OpenCore as fast as the guest
allows, with the uvm backend interface on top (`uvm-vmm run --bundle --control`).
What macOS needs beyond what hyperkit has is tracked in `../README.md`.

## Profiling a guest

`UVM_VMM_PROF=FILE` samples every running vCPU each `UVM_VMM_PROF_US` microseconds
(default 1000): guest RIP, stack and the exit that followed, plus what the VMM
spent on each kind of exit, port and device address every 100 ms. The guest is
unchanged and off means one test per VM entry and exit. FILE is written as the VM
runs, so a killed VM loses at most the last 100 ms. `../tools/kprof.py` reads it
and finds function names in a Kernel Debug Kit; its header describes the format.
`src/lib/uvm_prof.c` explains how ticks are attributed.
