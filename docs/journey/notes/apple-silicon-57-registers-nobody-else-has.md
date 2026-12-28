# Three million stops for registers that no newer Mac has

2026-12-28. Terminal took 2.4 s on macOS 11.0.1 and 11.7.11 with the plain screen and 1.0 s on 11.3, on the same M5 Max with the same VM. Every program of the slow ones, small or large, took two to three times the processor time, so no single step was to blame.

**How it was found.** Our VM program counted why the processor left the VM. In 6 s with Terminal 11.0.1 left it 3,239,472 times for system registers, 11.3 left it 4 times. 1.96 million were for `S3_4_c15_c0_4` and 0.85 million for `S3_4_c15_c2_1`: Apple's own registers of the A12Z for signed pointers and for the rights of pages. The kernels for the first Apple silicon developer Macs set them on every way in and out of the kernel. The kernels that Apple made for VMs from 11.3 on don't use them, and a processor of today doesn't have them, so each use stops the VM, and our program answers for it.

**The cure.** The kernel only wants to read back what it wrote. Any register that the processor keeps for each VM does that without a stop. Four registers were moved in the VM's copy of the kernel to `SCXTNUM_EL1`, `TPIDR2_EL0`, and the addresses of the last two hardware breakpoints. Four counters of what programs do, which count nothing in a VM, read 0.

**What failed on the way.**
- One register moved alone made the kernel hang without a word. It keeps the instructions that write these registers as numbers and compares them with its own code. The numbers have to be changed too.
- Then it waited for ever for bit 1 of the first register, with which an A12Z says that its key is in place. That loop is cut.
- The keys of the fifth kind for signed pointers looked free, but this kernel uses them.
- Leaving out "serial=1" doesn't stop the kernel from writing each message to the serial port, two stops for each letter, 51,000 in all, and neither does a device tree without a "boot-console". A serial port with a name that the kernel doesn't know does.

**What it brought**, from the click to Terminal's first picture, in turns with and without the cure, first starts left out:

| | without | with |
|---|---|---|
| 11.0.1, plain screen, 4 starts each | 2.41 s | 1.02 s |
| 11.7.11, plain screen, 6 starts each | 2.34 s | 1.04 s |

**What it costs.** Programs for finding faults in such a VM have two hardware breakpoints fewer. `UVM_SPARE=0` leaves the kernel as Apple made it.
