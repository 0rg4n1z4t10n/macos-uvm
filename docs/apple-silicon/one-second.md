# Getting to 1 s on a physical Apple silicon Mac

The owner's target of 2026-12-24: 1 s on bare metal. The end point is a first command answered inside the guest. **First results are in
[measured.md](measured.md): 200 ms from the start of our tool to macOS's first program**, on an M5 Max that is plugged in. The two rows
after that are still an estimate.

**Short answer:** 1 s looks reachable. The kernel is unlikely to be what stops us. The open part is what comes after it.

## Budget

| Part | Estimate | Based on | Shown by 0.0.5 |
|---|---|---|---|
| Our tool starts, places kernel and RAM disk | **Measured: 60 ms copied, 16 to 18 ms with the disk mapped.** Estimate was 50 to 150 ms | Copying 444 MB took 119 to 165 ms with the files cached and 0.4 to 1.1 s without, on a virtual M1 | `placed_in_memory`, and the "mapped disk" row |
| VM and processors created | **Measured: 3 to 4 ms** | | `vm_created_in`, "entered" |
| Kernel to first program | **Measured: 173 to 186 ms, once 76 ms.** Estimate was 200 to 450 ms | Another monitor with the same public entitlement starts Apple's iPadOS kernels up to launchd in 209 to 420 ms on M4 to M6 ([precedents.md](precedents.md)). That is its whole time, monitor start included; the kernel's part was 218 to 277 ms on an M5 Pro | "first program" |
| launchd in restore mode to our own job | 20 to 100 ms | 11.7 ms from its first line to its first start, in a published macOS 12 log | not covered |
| Our job loads and answers | 20 to 100 ms | Not measured. Loading libraries was slow under emulation | not covered |
| **Total** | **0.25 to 0.4 s** with the measured rows | | |

## Where the kernel's time goes, under emulation

One boot in QEMU on a hosted Mac, with a debugger attached. Only the proportions say anything, and they are rough, because the
debugger slows the driver part most.

| Part | Share of about 19 s |
|---|---|
| Early start, memory, scheduler | 13% |
| Reading the kernel collection's 218 entries and driver descriptions, before and after the self-tests (inferred from what the kernel asks for around these gaps) | 41% |
| Cryptography self-tests | 4% |
| Drivers start, RAM disk mounted, launchd loaded | 42% |

## What stands in the way, largest risk first

1. **Nothing of ours runs in the guest yet.** A first command needs our own program in the RAM disk, launchd told to start it, and
   its hash in the trust cache that our loader hands over. Until that works, 1 s is only a number for a guest that does nothing.
2. **A wait of about 100 ms** in most starts, more than half of the kernel's time. See [measured.md](measured.md).
3. **The RAM disk.** 366 MB is copied into the guest at each start. Mapping the file instead should remove most of that, but each
   page then costs a fault when it's first used.
4. **First use of guest memory.** Each new page costs a trip through the hypervisor. The Intel work found this to be a large cost.
   On Apple silicon it's unmeasured. Compare the 2, 4 and 8 GB rows.
5. **The driver list.** Reading 218 entries is the largest single block under emulation. Apple's collection is fixed, so only a
   collection of our own could shorten it, and the rule is to stay with Apple's production kernel where we can.
6. **What a real job needs on top.** This is recovery's small system. Each service that Xcode or a runner needs adds to it.

## Order of work after the report

1. Fix whatever stops the boot, if something does.
2. Take the biggest line from the report's time profile, not from this page.
3. Choose copied or mapped RAM disk, and the number of processors and memory, by the measured rows.
4. Our own first job in launchd's restore mode, with its entry in the trust cache. Then the target can be measured as defined.
5. Turn off the settings in [decisions.md](decisions.md) one at a time for the final benchmark.
