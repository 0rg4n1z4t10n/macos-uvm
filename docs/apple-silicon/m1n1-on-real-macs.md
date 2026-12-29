# Starting Apple silicon macOS with m1n1 (29 December 2026)

Research on Linux, nothing run. **[V]** = the cited page says so (most pages were read through a fetcher, as extracts, some from stored copies of
the last days); **[I]** = our own conclusion. Facts from m1n1 only, none of its code. What m1n1 does step by step at the hand-over, against our
loader: `asahi-m1n1.md`.

## In short

- m1n1 can start macOS on **real Macs, as a guest of its own small hypervisor, driven by a second computer over USB**. It's made for watching
  Apple's drivers at work, not for daily use: no page says that it starts macOS alone, without the second computer.
- **M1 to M3** are the supported way (macOS 13.5 and 14.8.3). **M4 and M5** start since autumn 2026 with Apple's memory guard emulated, slower than
  normal; no version is named as supported there. No page names a start on an M5 Pro or M5 Max.
- **Inside our VM it gives nothing.** It is written for the devices and registers of real Macs, which a VM lacks, and our loader already does the
  one thing we'd need of it.
- For `uvm` on real hardware ("bare metal"), the shorter way needs no m1n1: Apple's own boot loader starts a macOS volume that we prepared, as is.
  m1n1 becomes interesting there only if we want to change the kernel's start without a changed kernel file, or to watch a real start for our VM.

## 1. Chips and versions

| Chip | macOS under m1n1 today | Source |
|---|---|---|
| M1, M2 family | 13.5 and 14.8.3 are the versions it's made for [V] | 1 |
| M3 family | 14.8.3 [V]. A write-up from an M3 Pro (T6030, 14.7.7) reached some background programs at best; 13 tries, all ended in a fault or a hang [V] | 1, 2 |
| M4 family | starts with Apple's SPTM and TXM taken from the same macOS version and run in emulation; "we have not yet pinned a target" [V] | 1, 3 |
| M5 | the same, plus Apple's "exclaves" in a second VM beside macOS; the commands name the base M5 (T8142) only [V] | 1, 3 |
| M5 Pro, M5 Max (T6050, T6051 [I]) | the chips' numbers and serial port are in m1n1's source [V]; no report of macOS under it found | 4 |

**SPTM** is the reason for the split. From macOS 15 on M4 and later, Apple's kernel no longer manages the memory's page tables itself but asks a guard,
the SPTM, that runs in a special processor mode. Apple's boot loader loads that guard only for Apple's own kernel. With m1n1 in its place the guard is missing and the
kernel crashes; so m1n1 now loads the guard itself and imitates the special mode, which costs speed [V, 5]. Up to M3 the older way without SPTM applies in
the versions it supports. None of its named versions is newer than 14.8.3; 26 and 27 are reported for M4 and M5 only by implication (an M5 needs 26 or later) [I].

Nobody publishes how long such a start takes, how far each version gets, or whether the desktop appears with graphics.

## 2. What changes on the Mac, and what can be undone

| Step | Undone by |
|---|---|
| A second macOS on a volume of its own; Asahi advises against using the main one [V, 1] | deleting the volume |
| Recovery by holding the power button, with the Mac's owner's password; somebody has to be there [V, 6, 7] | |
| That volume's security set to Permissive (`bputil -nkcas`) and System Integrity Protection off (`csrutil disable`) [V, 1] | Startup Security Utility back to Full Security, which also removes m1n1 [V, 8] |
| m1n1 entered as what that volume starts (`kmutil configure-boot`) [V, 1] | same |
| Verbose start (`nvram boot-args=-v`) [V, 1] | `nvram -d boot-args` [I] |

- The setting belongs to **one volume**; other systems on the Mac keep theirs [V, 6, 7]. With a changed kernel, some keys aren't handed out [V, 6], so
  expect no Apple Pay, no iOS apps and trouble with FileVault on **that** volume [I].
- A second computer with a USB-C cable stays connected for every start [V, 1, 9]. It may be any Mac [V, 9].
- A failed start needs a forced restart by the power button. If the boot firmware itself were damaged, Apple's way back is a revive from a second Mac; nothing in the steps above
  writes firmware [I].
- An organisation's management can forbid lowering the security [I].

## 3. m1n1 inside our VM

- **As a boot loader: possible with work, but no gain** [I]. It looks for Apple's real serial port, interrupt controller, power management and
  watchdog by the device tree and chip number. Our VM has a VMApple device tree with a standard Arm interrupt controller and none of those. All m1n1 would do then is what our loader
  does: put kernel, tree and trust cache in memory and jump. Ours does it from outside, before the VM runs, so it costs no start-up time inside.
- **As a hypervisor: possible only from M3 on**, where Apple's Hypervisor framework lets a VM run a hypervisor of its own (macOS 15 or later).
  It offers the standard Arm part of that. m1n1 also relies on Apple's own extras (the SPRR and GXF registers, the way its interrupts are handed on), which our notes
  show aren't given to a VM; they'd need emulating, twice as deep [I].
- **It would not open real-Mac kernels to the VM.** Apple's kernel for VMs is a build of its own ("vmapple") without the SPTM, and that is the one we start [V, `kernel-entry.md`]. A kernel for a real Mac
  would need that Mac's chip imitated: interrupt controller, disk controller, graphics, Secure Enclave.
- **What it's good for to us:** m1n1's recordings of how real Macs talk to their devices, and its symbol and panic tools as an example (listed in `asahi-m1n1.md`, part 3).

## 4. The real-Mac way for `uvm`

What a runner job on the bare Mac needs, and who could bring it:

| Need | With m1n1 | Without m1n1 |
|---|---|---|
| Kernel, SPTM, TXM, device firmware | taken from the installed volume, same version exactly; Apple's files stay on that Mac | Apple's boot loader does all of it |
| Devices | real ones; macOS brings the drivers | same |
| Disk | a volume of its own; the job writes to it. Clean-up = put a snapshot or a fresh copy back before the next start | same |
| Start of a job | second computer sends kernel and commands for each start | choose the volume, restart. Changing the start volume from a running macOS needs the owner's password once per volume [I] |
| Clean-up | restart, restore the volume | same |
| Isolation | m1n1 could keep a job from other volumes; today it doesn't (it hands devices through) [I] | per-volume encryption only; a job with administrator rights can erase other volumes |
| Speed | slower on M4 and later; not measured | native |

So a "bare metal" mode of `uvm` would be: a prepared second volume with our reduced macOS, Full or Reduced Security where Apple's kernel stays as it is, Permissive only
if we change the kernel collection, restored from a snapshot between jobs. That is the "1 s on bare metal" goal's candidate too, but a real Mac's
own firmware already takes about 5 s before the kernel starts (an M4 Pro on 26.2 [V, 10]), which no loader of ours can shorten.

**First step if Pedro wants m1n1 itself:** a spare M1 or M2 Mac, a second macOS 13.5 or 14.8.3 on it, and any other Mac with a cable. His M5 Max is the hardest case: no report for that chip,
exclaves needed, and the security of a volume on his daily Mac lowered.

## 5. Licence

m1n1 is GPL-2.0-or-later from version 2.0.0 (October 2026); what was checked in before under MIT stays MIT [V, 11]. **The note in `asahi-m1n1.md` that
some files are MIT is true only for versions up to 1.9.9.** For us: read, don't copy; if a user wants it, `uvm` would run an unchanged m1n1 as
a separate program that the user names, with its licence and source link.

## Not found or not read

- Whether macOS 26 or 27 reaches the desktop under m1n1 on any chip, with or without graphics. The talk on the SPTM at the Chaos Communication Congress (this week) [V, 12] may say.
- `boogerlad/aura` and `aurora-silicon/m1n1`, two offshoots with M5 work: the first's page couldn't be read (the fetch service's limit), the second only seen in search results.
- Current text of `run_guest.py`: the stored copy (2 October) is older than the manual.

## Sources

1. https://asahilinux.org/docs/sw/m1n1-hypervisor/ (copy of 27 December)
2. https://gist.github.com/IntegralPilot/85c355124fe54e670e6d5586c7a07826
3. https://asahilinux.org/2026/11/progress-report-7-3/
4. https://raw.githubusercontent.com/AsahiLinux/m1n1/main/src/soc.h
5. https://asahilinux.org/2026/08/progress-report-7-2/
6. https://support.apple.com/guide/security/sec7d92dc49f
7. https://asahilinux.org/docs/platform/security/
8. https://asahilinux.org/docs/sw/m1n1-user-guide/
9. https://asahilinux.org/docs/sw/tethered-boot-macos-host/
10. https://eclecticlight.co/2026/02/03/what-happens-in-early-kernel-boot-on-apple-silicon (read for `asahi-boot-facts.md`)
11. https://github.com/AsahiLinux/m1n1/pull/696
12. https://asahilinux.org/2026/12/progress-report-7-4/
