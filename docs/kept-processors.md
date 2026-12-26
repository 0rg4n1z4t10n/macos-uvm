# One VM, guest after guest: a design

Proposed on 26 December 2026 by the host files stream, not built. It is for `uvm-vmm` on GitHub's Intel Macs, which go silent after some 17 VM starts ([`silent-macs.md`](silent-macs.md)).

## What it rests on

`vmm/tools/hvkeep.c` made one VM with four processors and used them 200 times, on one Mac (`056.log` on 52010843493-hostbase). Each round ran for a second, on all of the Mac's processors, with some 11,000 exits, and was stopped by `hv_vcpu_interrupt`.
120 of the rounds were like a new guest: first state of the processors, new memory. The Mac answered to the end and for the minute after. Bare VMs like these, made anew for each round, silenced a Mac after 25.

| Known | Not known |
|---|---|
| Processors that are kept can run, stop and get new memory hundreds of times | Whether a macOS guest wears a Mac out in another way as well |
| All of it works through Apple's public calls | Whether a second Mac does the same: this was one |

## How it would work

Apple's hypervisor ties a VM to its process and a processor to the thread that made it. So one process has to stay, with its threads, and guests have to come to it.

1. **The keeper** is a small program. It makes the VM and four processor threads once, and waits on a socket in uvm's own folder.
2. **`uvm-vmm` stays what callers start.** Same command line, process number, exit code and signals. It looks for a keeper, starts one if there is none, hands over its arguments, environment, folder and open files, passes signals on and ends with the guest's exit code. uvm and our scripts change nothing.
3. **Each guest gets a fresh copy of our VMM's code.** The VMM keeps its state in global variables, over 40 source files. Setting them back one by one would miss some. As a library (`uvm-vmm-core.dylib`), copied and loaded anew for each guest, it starts with all of them new.
4. **The library gets its processors from the keeper** where it now calls `hv_vm_create` and `hv_vcpu_create`. A guest with fewer processors leaves the others waiting. One with more than the keeper has runs in a process of its own, as today.

## What has to be put back between two guests

- **Memory:** everything the guest had mapped is unmapped (`hv_vm_unmap`), from a list that the keeper holds, then freed. New memory comes from the system, zeroed. Nothing of one guest reaches the next.
- **Processors:** all registers, the VMCS fields that `vmx_vcpu_init` doesn't write, floating-point state, the model-specific registers that the guest writes directly (`LSTAR`, `STAR`, `KERNEL_GS_BASE`, `TSC_AUX` and the like), the clock's offset, waiting interrupts, `hv_vcpu_invalidate_tlb`.
  The list of fields is read from a new processor once, when the keeper starts, and compared after each reset.
- **Threads:** a dozen or more for a usual guest (disks, network, vsock, shares, timers). They go through one wrapper that notes them. At the end each is cancelled and waited for. Most wait in calls where that is allowed; step 1 shows which don't.
- **Everything else the process holds:** files, vmnet's interface, Dispatch timers and signal sources, `atexit` functions, `exit` itself in 15 source files. The library's `exit` becomes "end this guest".

**If any of it isn't done within 2 seconds, the keeper ends itself** and the next guest gets a new one. That costs the Mac one more VM start, as today, and never a guest that starts on leftovers.

## Where it is on

Only where the Mac is a VM itself (`kern.hv_vmm_present` is 1), and off with `UVM_VMM_KEEP=0`. A real Mac doesn't wear out as far as we know, and there a process for each guest is the better wall between two guests.
One keeper serves one user and one guest at a time, and ends 10 minutes after its last guest.

## What it costs and brings

- A crash of the VMM takes the keeper with it, not only its guest. The next start makes a new one.
- Bugs that only show in a process's second guest become possible. Every test has to run a guest second as well as first.
- For users: a job on GitHub's Intel Macs could start any number of containers. Today it's 12 to be safe.
- For us: sessions wouldn't have to end after 12 starts.
- It does nothing for Apple silicon, where uvm uses Apple's Virtualization framework.

## In steps, each able to end it

1. **On Linux with KVM:** the VMM as a library, two guests one after the other in one process, then 100. The same checks as today have to pass for the second and the hundredth.
2. **One Mac, macOS guests:** up to 40 starts in one keeper, a line for each. This is the only step that goes past 12 starts, and it answers what the test above left open. If the Mac goes silent before 25, the design is dropped.
3. **uvm's own tests** with a keeper, then a release with it on for GitHub's Macs.
