# uvm on Apple silicon: one start contract for both kinds of Mac

The boot test's start program for Apple silicon was written to take the same arguments, settings, events and exit statuses as the
Intel one (`IMAGE VMDIR`, `DISKS`, `NET`, `EVENTS_FD`, the agent's socket in `VMDIR/vsock`). That made the first step into uvm small:
the `vmm` backend now runs the guests of the Mac's own processor, and only three things differ for arm64.

- **The base** is made by the start program itself (`uvm-start --make-base`), from Apple's restore image, with no administrator
  password. `uvm recovery base` runs it and keeps the result as the image `recovery:arm64`: `base.img` as its disk, the kernel and
  the other files that belong beside it in the image's `boot/` folder, where Intel images keep their kernel collection.
- **A start** reads those files beside the image, so uvm makes `VMDIR/base/` with a hard link to the instance's disk and links to
  the files, and names that `base.img`.
- **Choosing a backend:** such images go only to uvm's own VMM, never to the Virtualization.framework backend that uvm also has on
  Apple silicon.

Everything else (the agent client, `exec`, exit codes, logs, stopping a VM that ignores being turned off) is shared code. On Linux,
the stand-in for the start program that the port tests use learned `--make-base` and checks the files beside `base.img`, so the
arm64 path is tested with `UVM_VMM_ARCH=arm64` without a Mac. The parts build on Linux too, so the PKG carries them in
`libexec/macos-uvm/arm64/`.

What isn't there yet: changes to the system disk kept over a stop (the base is read-only and the guest keeps them in memory), the
network check, `from: recovery` builds and push and pull of arm64 images.

## Found on GitHub's Apple silicon Mac

GitHub's Apple silicon Macs can't start these VMs, but they can install the PKG, make the base and run every uvm command up to the
start. That check found a fault no Linux test could: on an Apple silicon Mac, uvm looked for `uvm-start` beside the Intel VMM's
core first, found the Intel program (which the PKG ships for Intel Macs) and handed it `--make-base`. uvm now takes only
`libexec/macos-uvm/arm64/uvm-start` on Apple silicon. The same check also confirmed that installing over 0.0.12 keeps its images,
that every arm64 part is signed, that `uvm-start` has the hypervisor entitlement, and that nothing installed is quarantined.
