# 1. First boot: a VMM of our own, and firmware

23 December 2026, 03:00 to 23:15 UTC. From "GitHub's Macs can't run macOS VMs" to a root shell in macOS, in 20 hours.

## Where we started

- The first finding was that GitHub's hosted Macs can't start macOS VMs at all. That was true for Apple silicon: those Macs refuse Apple's hypervisor (error 0xfae9400f). The owner remembered that the Intel ones could. A probe on 23 December showed that `macos-15-intel` gives a job a working hypervisor, so every experiment from then on ran there.
- Apple's Virtualization.framework starts macOS only on Apple silicon. For Intel, something else had to do it.
- The target was 3 seconds. The best published cold start of stock macOS that we found was 11.2 s to SSH ([boot-time.md](../../boot-time.md)).

## Three ways, tried side by side

| Way | How far it got | Why it stopped or stayed |
|---|---|---|
| Apple's Virtualization.framework with its EFI, then OpenCore and `boot.efi` | The kernel was loaded and firmware services ended. Then the VM stopped with "internal virtualization error" | See below |
| QEMU with Apple's hypervisor | macOS 15 recovery up to its screen: kernel at 20 s, screen at 140 s | Works, but gives no say over what happens before the kernel. Kept as the reference |
| Our own VMM, `uvm-vmm`, from hyperkit (BSD licence) | macOS 15 recovery up to its screen: kernel at 21 s, screen at 132 s (run 51384709610, 17:05) | Became the product |

**Why Apple's framework was given up on Intel.** GitHub's Intel Macs run with System Integrity Protection off, so its log could be read without gaps. It said `FIXME: "Two bytes opcode 0xba"`: the framework emulates only plain moves on device memory, and the kernel uses `bt`.
We changed that instruction to `testb` in the loaded kernel, and the next message was `FIXME: "Opcode 0xf6"`. Every access to a device in the kernel and its drivers would have needed the same change.
Before that: its private debugger port ends the VM on Intel, and telling the kernel to use the newer interrupt controller mode (`x2apic=1`) didn't help either.

## What stopped macOS in our VMM, one thing after the other

| What we saw | What was wrong | Fix |
|---|---|---|
| The first processor never left its reset address | Control bits of the processor's VM mode started from a stray read; one that must be off was on | Start from zero (cba9a453) |
| "Failed to emulate" at the first instruction from the firmware's ROM | Instructions could be read from memory, not from the boot ROM | 437ab240, 19677505 |
| The boot loader found no memory, later a panic in the kernel's memory map | Memory sizes in the wrong unit; `boot.efi` takes them from OpenCore's table | 43fd810a, 3ed57702 |
| Panic "Local APIC version 0x10" | hyperkit reports an old interrupt controller | Version 0x14 (6328d3b3) |
| Only one of four processors started | macOS starts processors from any processor and by another kind of message than Linux | ad956c0c, 6f49ba7a |
| The system disk timed out every 30 s | Two faults. An interrupt's address was only taken over when it was switched on; and hyperkit's tables name another interrupt line than the one its code used, off by one | 87dd787d, b5f9115c |
| Stop at 150 s: "Failed to emulate instruction 0f 28" | The framebuffer had moved; Apple's hypervisor said the new mapping was fine, but accesses still stopped the VM. Why is not known | Emulate 128-bit moves (b4398628) |

After the disk fix macOS's `launchd` ran at 32.8 s (run 51348963643), and at 17:05 the recovery screen was there.

![macOS 15 recovery in our own VMM, 23 December 17:05 UTC: it asks for a mouse](../pictures/01-recovery-screen-in-our-vmm.png)

*macOS 15 recovery in our own VMM, 23 December 17:05 UTC: it asks for a mouse*

**A false trail that cost hours:** jobs that "hung" were not hanging. A `tail -f` left over in a script kept a pipe open, so the step never ended (4f0d8a80).

## The edk2 bug on the side

One open edk2 issue, 10576, was solved along the way: the firmware's serial driver says it writes, and nothing arrives under Apple's framework.

1. **Reproduced** on GitHub's Mac: a successful write, 0 bytes at the host.
2. **Cause:** the driver sets up a port's queues only after telling the device that it is ready. The virtio standard wants them before, and Linux does it so. Apple's device ignores late queues. That is inferred, as its source is closed, but a QEMU changed to ignore late queues shows the same symptom, and the same fix cures it.
3. **A wrong turn:** the first patch skipped the control queues and hung, so we said that Apple's device needs their handshake. It doesn't. The patch had left a timer running that read a queue nobody had set up.
4. **Proof:** Intel with macOS 15 and 26, and the owner's M5 Max: 300 of 300 lines each way with the fix, none without. Later also Cloud Hypervisor, kvmtool and libkrun. libkrun showed a second bug, a port opened twice.
5. **Cut down:** seven commits became four separate changes after the owner asked for no bloat. Nineteen reviews by reviewers who hadn't seen the code found two real bugs in our own smaller version. Nothing was sent to edk2's project; that step is the owner's.

## From the screen to a shell

The owner's idea at 20:04 changed the plan: recovery itself may be all we need. It is a small macOS (1.1 GB) whose system volume isn't sealed, so its files can be changed.

- The first two tries to make a changed copy failed: a freshly made volume can't start, because `boot.efi` takes the kernel from a second volume, Preboot, inside the same container. Copying the whole disk and changing the copy worked.
- Our program was entered as one of `launchd`'s jobs. `launchd` read the job files and not only its cache, so both had to be changed. Recovery's own supervisor shut the system down when its screens were missing, so it had to go too.
- Recovery has no `base64`, no Python and a Perl without modules. The serial shell decodes with Perl's `unpack`.
- 23:15: **a root shell 56 s after the VM's start.** (Another session that night: 77.3 s, on a slower Mac.)

Sources: [vmm/README.md](../../../vmm/README.md), [vmm/firmware/README.md](../../../vmm/firmware/README.md), the commits named above, the edk2 stream's own account.
