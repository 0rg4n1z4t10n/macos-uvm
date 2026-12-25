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

## Memory kept ready: `uvm-mem` (off by default)

On a Mac that is a VM itself, like GitHub's Intel Macs, the guest's first use of
each 4 KB costs 0.05 to 0.1 ms. Two steps make it one stop for 2 MB:

    sudo build/uvm-mem 2048 &        # holds 2,048 MB for the VMs to come
    UVM_VMM_MEM_KEEPER=1 ...         # in the environment of uvm-vmm-core

`uvm-mem MB` takes 2 MB pages while the Mac still has them, so start it early. It
prints how many it got ("uvm-mem: 830 blocks of 2 MB"), lends them to one VM after
the other, takes them back when the VM's process has exited, and clears them
before the next VM can get them. **That memory is gone for the Mac's other
programs until `uvm-mem` ends**, VM or not, so it's for build machines, and
whoever starts it should show the amount.

- It serves root and its own user only. The VMM has to see its Mach service
  (`macos-uvm.memory`), so start both from the same login session.
- Without `uvm-mem`, or once it has nothing left, the VMM says so in its log and
  goes on with plain memory. A VM may be larger than what `uvm-mem` holds.
- SIGTERM ends it, and the Mac has the memory back once the VMs that use it have ended too.
- The kept kernel (`UVM_VMM_READY`) is copied then, not mapped.
- Tried on GitHub's Intel Macs with macOS 15 only. A physical Mac gains little.
- What `uvm` has to do to offer it, isolation, tests and figures: `../kernel/FIRST-USE.md`.
