# An Intel macOS kernel on our VMM's devices, on an ARM processor (28 December 2026)

**Found:** our own builds of the 10.9.5 and 15.6 kernels start on the open engine Hybrid Hypervisor with our VMM's devices, up to their first program and a clean restart. No Mac was needed.

**How:** QEMU emulates an ARM machine that can run VMs, Linux with KVM runs in it, and a few hundred lines answer Apple's hypervisor calls on KVM. The engine believes it's on a Mac.

**What went wrong on the way:**
- Swift's compiler on Linux gave up on two constant expressions, so they are plain numbers now.
- Memory reads that ended exactly at their last byte counted as split over two pages in our interpreter: the first instruction already failed.
- A device's answer to a port read tried to set the guest's register while the processor was running, and waited for ever. Port reads now give their value back.
- The engine compares the interrupt controller's address without its flag bits; with one set, its timer never ran.
- The 15.6 kernel reads a processor register (0x17) that we answered with a fault, and halted before its first line.

**Dead end:** none of the older interrupt chip's interrupts arrive; macOS masks that chip, so it stays so.
