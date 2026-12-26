# Fastest cold boot of a minimal macOS VM on Apple silicon

Research date: 2026-12-24. **[V]** = read in a cited source, listed in the detail page named beside it. **[I]** = our
inference. Nothing on this page has been run on a Mac yet. Web sources were mostly read as extracts, so exact constants
have to be checked again before coding.

## Bottom line

**Load Apple's own VM kernel straight into memory with a small monitor of our own on Hypervisor.framework, with no
Apple firmware in between.** It is the only route found that can plausibly get real macOS under 3 s.

- **It works today in someone else's code [V].** [Ambrosia](https://github.com/steelbrain/ambrosia) enters Apple's
  unmodified-on-disk kernels from macOS 12.6 to 27.2.1 under Hypervisor.framework, with the guest's SIP on.
- **It needs nothing special from the Mac [V].** The public `com.apple.security.hypervisor` entitlement is enough, with the
  host's SIP on. `vphone-hv`, another project's monitor, runs that way and reaches launchd 0.2-0.4 s after start on M4 to
  M6 chips, though with a different Apple kernel, not macOS.
- **It doesn't reach 3 s by itself [V].** An untrimmed macOS guest under Ambrosia still takes 10-25 s to answer SSH. Almost
  all of that is launchd and the services it starts, so trimming them stays the larger job.
- **It changes the kernel in memory [V].** From macOS 14, Apple's kernel has to be changed in the guest's memory (19
  instructions). See [Decisions](#decisions).

## Where the time goes

| Stage | Virtualization.framework | Our own monitor |
|---|---|---|
| Start the VM service and devices | 0.3-0.65 s [V] | about 0.01-0.05 s [I] |
| Apple's firmware: AVPBooter, iBoot stage 1 and 2 | most of 2-3 s [V for the total] | none |
| Load the kernel (81 MB unpacked) | inside the 2-3 s | about 0.04-0.15 s [V, other kernel] |
| Kernel to launchd | about 0.6-1 s [I] | about 0.3-0.7 s [I] |
| launchd to our agent, stock services | 8-25 s [V] | the same |
| launchd to our agent, almost nothing started | not measured by anyone | not measured by anyone |

So Virtualization.framework spends about 2.5-4 s before any of our code can run [I], and no public or private setting
was found that shortens Apple's firmware. Our own monitor leaves about 2 s of the 3 s budget for userland.

## Routes, ranked

| # | Route | Expected start to agent [I] | Effort | Runs Xcode? | Main risk |
|---|---|---|---|---|---|
| 1 | Own monitor, Apple's kernel, launchd held back or replaced | 1.5-3 s | large | likely, untested | shared pointer-authentication keys, no Secure Enclave, licence |
| 2 | Route 1 with recovery's system as the base | 1-2 s to our process | large, after 1 | partly (see the Intel findings) | modified BaseSystem untested on arm64 |
| 3 | Ambrosia with its patched QEMU, trimmed guest | 2.5-5 s | small to try, medium to ship | same as 1 | GPL/LGPL terms, QEMU build of our own |
| 4 | Virtualization.framework, trimmed guest | 4-7 s | small | yes | can't get under about 3-4 s |
| 5 | Route 4 with a trimmed kernel collection | 0.1-0.4 s less than 4 | medium | yes | nobody has shown it on macOS 26/27 or M4/M5 |
| 6 | KidoDarwin: open-source kernel through Apple's Linux loader | under 1 s [V, their claim] | small | **no**, Apple's programs don't run | useful only for portable jobs |

**Order of work:** measure kernel entry to launchd on the M5 Max (the test below); try `/etc/rc.server` on an ordinary
Virtualization.framework guest, because that helps routes 1 to 5 alike; then build route 1 out. Keep route 4 as the
supported fallback, and for installing guests, which route 1 can't do.

## Answers to the five questions

### 1. Between start and the kernel, under Virtualization.framework
Details: [vz-boot-chain.md](apple-silicon/vz-boot-chain.md)

- Service start, AVPBooter, iBoot stage 1 (from the auxiliary storage), iBoot stage 2 (from the guest's Preboot), boot policy,
  then the kernel. Nobody has published the split [V].
- The hooks that would help (own ROM, stop in iBoot, DFU, debugger) need `com.apple.private.virtualization`, which an
  ordinary or Developer ID signature can't carry. They'd need the host's protections weakened, so they're out [V].
- **Paired recovery is not a shortcut here.** Startup Options shows about 15 s after start, no faster than a stock boot to an
  agent [V], and iBoot checks recovery's system image, so we can't put our own process in it [I].

### 2. Our own monitor on Hypervisor.framework
Details: [kernel-entry.md](apple-silicon/kernel-entry.md), [qemu-vmapple.md](apple-silicon/qemu-vmapple.md),
[precedents.md](apple-silicon/precedents.md), [direct-boot-notes.md](apple-silicon/direct-boot-notes.md), [asahi-m1n1.md](apple-silicon/asahi-m1n1.md),
[asahi-boot-facts.md](apple-silicon/asahi-boot-facts.md)

- **Entry:** EL1, MMU off, x0 = physical address of `boot_args`. The kernel applies its own fixups, and the loader picks the
  random slide by where it places the kernel [V].
- **Must exist:** GICv3 with the virtual timer on PPI 27, PSCI for extra CPUs, a clock (a missing one costs 30 s), and a device
  tree with a 256-byte random seed, memory size, CPU states and the memory map [V].
- **For a real disk:** PCIe with message interrupts, a virtio disk with Apple's IDs, a working AES engine from macOS 26 [V].
  A RAM disk root avoids all three [I].
- **SPTM and TXM:** not used by the VM kernel in Apple's newest published source (macOS 26.5) [V]. macOS 27 looks the same [I].
- **Pointer authentication:** the kernel asks the hypervisor for its keys with `hvc #0`. The public framework refuses the call
  itself and never tells the monitor. From macOS 14 the kernel then spins [V]. Two ways to change that in the guest's memory:
  - Replace each spin with `nop` and load one key set on every CPU, so all processes share it [V, Ambrosia does this].
  - Turn each call into `hvc #1`, which does reach the monitor [V, one person's probe]. The monitor can then set the
    return-address keys (B) for each process as macOS expects. The other keys (A) still have to be shared, because the kernel
    asks for a user-only diversifier that the public framework doesn't offer [I]. Our test uses this form by default.
- **SIP, unsealed root, boot arguments and the trust cache** become inputs we write for each boot, with no trip through
  recovery [V for the mechanism, I for our use].
- **Recovery's kernel and RAM disk:** no source shows it on Hypervisor.framework with macOS. Ambrosia doesn't boot recovery, but it has
  code for a restore RAM disk [V], and another project boots a Mac recovery RAM disk to a root shell in emulation [V]. The kernel,
  a device tree, a trust cache and `rd=md0` should be enough [I]. That is what our test does.

### 3. A trimmed kernel
Details: [custom-kernels.md](apple-silicon/custom-kernels.md)

- **Our earlier page is out of date.** [boot-time.md](boot-time.md) says custom kernel collections can't boot in these guests.
  That held until guest 14.3. From 14.4 people report booting them, up to about 15.x. Nobody has confirmed 26 or 27, or an M4
  or M5 host [V]. Third-party kexts added beside Apple's kernel are still refused [V].
- Kernels built from source fail in VMs on M2 and M3 hosts [V]. Apple's own KDK release kernel is the safer base [I].
- Dropping kexts should save only 0.1-0.4 s [I]. It isn't worth doing before the firmware and launchd work.

### 4. Our own first process and vsock
Details: [process-1-and-control.md](apple-silicon/process-1-and-control.md)

- **Try first: `/etc/rc.server`.** launchd has a built-in boot task that runs this file, which doesn't exist by default. If
  the script never returns, launchd should never start its services, with Apple's launchd and the sealed system untouched
  [V for the task, I for the effect].
- Our Intel trick, a script in launchd's place, carries over to recovery but not to full macOS as it is: attaching the system
  libraries failed when the first process was bash [V, our logs].
- Vsock should work from the first process on. Let the guest connect out to the host, and keep the serial port for debugging,
  because it slows the boot [I]. A monitor that isn't Apple's has already driven macOS's own vsock driver [V].

- **Try second: launchd's restore mode.** In a published Apple restore boot of a macOS 12 VM, launchd skipped the disk checks, mounts
  and self-tests and started its first program 11.7 ms after its own first line [V]. The device tree setting
  `osenvironment` = `upgrade` and the boot argument `-restore` select it, and our loader sets both. Our own job in that mode is
  untested.

### 5. Two macOS guests at a time
Details: [limits-and-licences.md](apple-silicon/limits-and-licences.md)

- **Where:** Virtualization.framework refuses a third macOS guest with `virtualMachineLimitExceeded`. Linux guests aren't
  counted [V]. The count appears to be kept in the kernel [I].
- **Licence:** up to two extra copies of macOS in VMs per Mac, for development, testing, macOS Server or personal use [V]. It
  counts copies whatever runs them, so our own monitor keeps to two as well [I].
- **A bug to plan for:** on macOS 26.0 to 26.5 people report that ended guests stay counted until the Mac restarts [V].

## Decisions

These are the owner's.

1. **Changing Apple's kernel in memory: accepted by the owner on 2026-12-24.** Route 1 changes 19 instructions in the guest's memory
   and nothing on disk. The macOS licence says closed parts may not be modified [V].
2. **Public images.** Both macOS licences forbid redistributing macOS, and Xcode's forbids hosting it [V]. An image on GHCR
   that contains either conflicts with that on its face [I]. A manifest that fetches macOS from Apple on the user's Mac doesn't.

## The test
[`arm64-boot-test/`](../arm64-boot-test/README.md) starts the kernel this way and times each stage. It has not run on a Mac with a
hypervisor yet.
