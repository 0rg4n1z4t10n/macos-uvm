# All of macOS on Apple silicon, from 27 down: the plan

28 December 2026. A plan only: nothing here has run. It follows the first tries with Intel guests. The rule for it is Pedro's: **start the system almost unchanged, and give each change its reason.** A trimmed, fast form comes later.

**[M]** measured on Pedro's Mac with recovery, **[L]** read on Linux in Apple's images, **[O]** published by others, **[G]** guess.

**In short:** first let Apple's own framework install 27.3.1 once, and start that disk with our monitor. It shows what a right disk looks like, so a failure can only be ours. From then on, build the disks ourselves, down to 11.
One project already starts disks installed that way, 12.6 to 27.2.1, with its own loader and a changed QEMU, up to remote login ([Ambrosia](https://github.com/steelbrain/ambrosia), GPL, read and not copied) **[O]**. So the way is open.

## What a full 27.3.1 needs beyond recovery

| | Today, with recovery | A full system | Change of ours, and why |
|---|---|---|---|
| **Start disk** | One read-only volume. One branch of the kernel is skipped, because we write that disk anew [M] | System, Preboot, Recovery and Data in one container. System is a snapshot with Apple's seal | None, if the disk is Apple's: we hand over the seal's hash and take the skipped branch back |
| **Kernel and trust lists** | From the restore image | The same files, in Preboot | None. First from the image as today, later from Preboot, so that an update inside the VM works |
| **Data volume** | Empty, in memory, made by our first program | Lasts, and joined with System by fixed links | None. Each VM gets a copy that shares its blocks with the first |
| **Cryptexes** | Recovery has its libraries inside | Two more images with the library cache and Safari, which the kernel or a service attaches early [G] | None expected. We've had both volumes in place for Safari already [M] |
| **Set-up without a login** | Not there | Setup Assistant waits for a person | Three files on the Data volume before the first start: "set-up done", one user, and our service. It's what an administrator could do, and it changes no program |
| **Secure element** | The VM's key store driver with our AES device. Its storage for keys answers "nothing stored" after 50 ms [M] | The same driver; a user's keys must open again at the next start | The storage becomes a real one, a small file per VM. That's *less* of a change than today [G] |
| **Settings store** | Read only | The system writes to it | A file per VM |
| **Process 1** | Our program, then Apple's launchd | Apple's launchd from the start | None. Our agent becomes an ordinary service |

**Services.** 14.6.1 has 398 services, of which 66 start by themselves [L]. Some look for things that a VM lacks: Bluetooth, Wi-Fi, brightness, fingerprints, temperature. Apple's own VMs run the same list without that hardware, so all of them stay on.
The ones to watch are those that wait for keys: `keybagd`, `usermanagerd`, `AppleCredentialManagerDaemon`, `mobileactivationd`. In recovery it was such a wait that kept every app in a sandbox from opening [M].

**What stays out:** FileVault, Touch ID, Apple Pay and anything else that asks a real secure element. Signing in with an Apple ID needs a Mac that Apple knows, so probably that too [G].

## Two ways to get the disk

| | A. Apple's framework installs it | B. We build it |
|---|---|---|
| How | Virtualization.framework restores Apple's image on the Mac, once | We fetch the parts and let Apple's own tools (`newfs_apfs`, `asr`, the sealing tool) put them together, as root *inside our recovery VM*. Nothing on the Mac needs an administrator |
| Download | The whole image, 25.7 GB for 27.3.1 | 13.8 GB |
| Good | Apple's layout, seal and Preboot. If it doesn't start with us, the fault is ours | No large file in between, works for 11 too, repeatable for the product |
| Bad | Only 12 and later: the images of 11 have no part for a VM [L]. A Mac with an older macOS may refuse a newer guest. Apple's server has to approve each installation | We must get the layout right. The volume in the image has **no seal** [L]: the installer makes it from a list (79 MB) that comes with the image, and the result must equal Apple's hash |

**A first, for 27.3.1 only.** It answers one question at a time. B comes right after, with A's disk to compare against, and serves every other release.

## Room and download

| Release | Whole image | Parts for a VM (B) | Disk, about |
|---|---|---|---|
| 27.3.1 | 25.7 GB | 13.8 GB | 17 GB |
| 26.6.2 | 19.8 GB | 16.6 GB | 20 GB |
| 15.6.1 | 16.8 GB | 14.5 GB | 18 GB |
| 14.6.1 | 14.8 GB | 13.6 GB | 16 GB |
| 13.6 | 12.9 GB | 12.0 GB | 14 GB |
| 12.6.1 | 14.1 GB | 12.6 GB | 16 GB |
| 11.7.11 | 11.5 GB, an update | about 7.5 GB, by the Intel figures | about 18 GB, likewise |

Sizes from Apple's own lists in the images [L]; the disk is the system, the libraries and the first data, before the VM writes anything. 27 is smaller for B because its libraries for Intel programs are a part of their own (6.5 GB), which we leave out at first.

**The test folder on Pedro's Mac** may hold 128 GB and has about 105. A needs up to 45 GB for a while, the image and the disk side by side, and 17 to 20 afterwards. So 20 to 25 GB must go first: files of Apple's that we can fetch again and whose tries are done.
B fits into what's free today, if the parts are unpacked as they arrive and not kept. After each release its disk goes before the next one comes; its settings, logs and checksums stay.

## On the way down

- **26 to 15:** the libraries for Intel programs are in the same image, so 4 GB more. The images are encrypted; Apple's public key service gives the key, as for 27 today [M]. 26 encrypts something while it mounts its disk, not tried with our device.
- **From 15 on** the system insists that the Data volume is encrypted, unless it's told that there's no secure element [O]. B has to follow that.
- **14 and 13:** plain images, two cryptexes. Up to 14.0 all programs share their pointer keys.
- **12:** no cryptexes; the libraries lie on the system volume, as in recovery.
- **11:** only B, with the kernel that we join ourselves. Drawing with the graphics chip on 11.0.1 to 11.3.1 waits for Pedro's decision on 11.4's drivers.

Order: 27.3.1, 26.6.2, 15.6.1, 14.6.1, 13.6, 12.6.1, 11.7.11, then the first build of each.

## The first three tries on the Mac

1. **Apple installs, Apple starts.** 27.3.1 with Apple's framework into the test folder, one start with it, then off. We note the volumes, whether Data is encrypted, the seal, and the time to the login window as a yardstick. *Asks:* does the Mac's own macOS allow a 27 guest?
2. **We start a copy of that disk.** Our loader hands over what Preboot holds and the seal's hash. No window, everything written to the console. *Passes* when the system volume mounts with its seal, launchd starts and a service of the full system answers.
3. **First command, then the desktop.** The three files on the Data volume, our agent as a service, a command's answer; then the login window or, with automatic login, the Finder. *Counts:* time from the start to the first answer, and which services wait for more than a second.

If 2 fails at the disk or the keys, a small try between: the same system volume with our own Data volume, which is what works with recovery today.

## Sources

Apple's restore images, by names and sizes (`compat/arm64/restore_facts.py`); our notes on [Apple's start of a VM, the published ways round it and process 1](https://github.com/0rg4n1z4t10n/macos-uvm/tree/claude/apple-silicon-boot-wmwqgu/docs/apple-silicon); [all of macOS on Intel](../full-macos.md); Ambrosia's documents.
