# All of macOS on Apple silicon, from 27 down: the plan

28 December 2026. A plan, of which the first of three tries has passed on Pedro's Mac: 27.3.1's system volume, sealed in our VM, equals the hash that Apple signs. It follows the first tries with Intel guests. The rule for it is Pedro's: **start the system almost unchanged, and give each change its reason.** A trimmed, fast form comes later.

**[M]** measured on Pedro's Mac with recovery, **[L]** read in Apple's images, **[O]** published by others, **[G]** guess.

**In short:** build a 27.3.1 disk ourselves, with Apple's own tools inside our VM, and start it with our monitor. It needs no change to Pedro's Mac and no step of his. Apple's framework could install 27.3.1 there too, since the Mac has the part that the image asks for.
But it can't run in our sandbox, so it would be a step of Pedro's. It stays the yardstick, if our own disk doesn't start.
[Ambrosia](https://github.com/steelbrain/ambrosia) already starts disks that Apple installed, 12.6 to 27.2.1, up to remote login **[O]**, so the way is open.

## What a full 27.3.1 needs beyond recovery

| | Today, with recovery | A full system | Change of ours, and why |
|---|---|---|---|
| **Start disk** | One read-only volume. One branch of the kernel is skipped, because we write that disk anew [M] | System, Preboot, Recovery and Data in one container. System is a snapshot with Apple's seal | None, if the seal equals Apple's: we hand over the seal's hash and take the skipped branch back |
| **Kernel and trust lists** | From the restore image | The same files, in Preboot | None. First from the image as today, later from Preboot, so that an update inside the VM works |
| **Data volume** | Empty, in memory, made by our first program | Lasts, and joined with System by fixed links | None. Each VM gets a copy that shares its blocks with the first |
| **Cryptexes** | Recovery has its libraries inside | Two more images with the library cache and Safari, which the kernel or a service attaches early [G] | None expected. We've had both volumes in place for Safari already [M] |
| **Set-up without a login** | Not there | Setup Assistant waits for a person | Three files on the Data volume before the first start: "set-up done", one user, and our service. It's what an administrator could do, and it changes no program |
| **Secure element** | The VM's key store driver with our AES device. Its storage for keys answers "nothing stored" after 50 ms [M] | The same driver; a user's keys must open again at the next start | The storage becomes a real one, a small file per VM. That's *less* of a change than today [G] |
| **Settings store** | Read only | The system writes to it | A file per VM |
| **Process 1** | Our program, then Apple's launchd | Apple's launchd from the start | None. Our agent becomes an ordinary service |

**Services.** 14.6.1 has 398 services, of which 66 start by themselves [L]. Some look for Bluetooth, Wi-Fi or a fingerprint reader. Apple's own VMs run the same list without them, so all stay on.
The ones to watch wait for keys: `keybagd`, `usermanagerd`, `AppleCredentialManagerDaemon`, `mobileactivationd`. In recovery such a wait kept every app in a sandbox from opening [M].

**What stays out:** FileVault, Touch ID, Apple Pay and anything else that asks a real secure element. Probably signing in with an Apple ID too [G].

## Two ways to get the disk

| | A. Apple's framework installs it | B. We build it |
|---|---|---|
| How | Virtualization.framework restores Apple's image on the Mac, once | Our VM starts Apple's own restore disk (384 MB, not encrypted) and uses the tools on it as root: `newfs_apfs`, `asr`, `mtree`, `apfs_sealvolume` are all there, in 27.3.1, 26.6.2 and 14.6.1 [L] |
| Works for | 12 and later. The images of 11 have no part for a VM [L] | All |
| **On Pedro's Mac, 26.7.2** | A 27 guest is allowed. The image asks for macOS 13 or later and for **MobileDevice 1853 or later** [L], a part of macOS that Xcode 27 or Apple's "Device Support" package brings. The Mac has 1860.49.2 [M], so nothing has to be added | No change |
| **In our sandbox** | No. It has to talk to services of macOS that our rules refuse, the installer's among them, and our program is signed for the Hypervisor framework only. Read in our rules, not tried | Yes, like every VM of ours |
| Good | Apple's layout, seal and Preboot. A failure can then only be ours | Repeatable, and what the product needs |
| Bad | A step of Pedro's own (below) | We must get the layout right |

**B first, with 27.3.1.** The largest part can be proved without A: the system volume in Apple's image has **no seal** [L]. The installer makes it from a list (79 MB) in the image, and the result has to equal the hash that Apple signs. If ours does, that volume is right to the last byte.
What stays open is the rest: Preboot, the Data volume and how they're tied together. Apple's own installer program is on the restore disk too (`restored_external`) and shows the steps by its log.

**A as the yardstick, only if B's disk doesn't start: the same 27.3.1, installed by the boot test app.** Outside of the sandbox, with a second right in its signature (`com.apple.security.virtualization`, which any developer may use). Pedro would see one button and a question before it: 25.7 GB from Apple, 17 GB for the disk, no
password, no change to the Mac. Then a bar for the download and one for the installation, and "done". The download takes 35 minutes at 100 Mbit/s, the installation 10 to 20 minutes [G]. The Mac stays usable; only our own experiments wait.

**What Ambrosia does and we'd do differently.** It is firmware for a changed QEMU, in Rust, under GPL-2.0-or-later or LGPL-3.0-or-later. It takes Apple's place between the disk and the kernel: reads Preboot, fills in the device tree, unpacks the kernel. We do the same in the monitor, with a kernel prepared once (0.4 ms instead of
unpacking at each start), build the disk ourselves, give each program its own keys for return addresses where it shares all, and have the Mac's graphics card, without which it shows no desktop. From its published notes, to keep in mind: the node `avp-sealed-registers` must stay for 27, and from macOS 15 on Data counts as encrypted.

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

From Apple's own lists in the images [L]; disk means before the VM writes anything. 27 keeps its libraries for Intel programs in a part of their own (6.5 GB), which B leaves out at first.

**The test folder on Pedro's Mac** may hold 128 GB and has about 105. B needs 17 GB for the disk, and 11 more while the system's image lies beside it. So either 5 GB go first, or the image is read straight from Apple's server while it's copied, which our reader does for 11's images already and would have to learn for 27's
encrypted form. A needs 43 GB for a while. Nothing is deleted for this yet. After each release its disk goes before the next one comes; its settings, logs and checksums stay.

What could go, 101 GB of tries, all of which can be made or fetched from Apple again [M]:

| | GB |
|---|---|
| Three disks of 11.x with the full library cache, not needed since two small files do its work | 12 |
| Library caches and drivers taken out of full 11.0.1, 11.2.3 and 11.3 | 6.6 |
| Big Sur's downloads | 7.2 |
| Plain screens of 11.0.1, 11.7.11 and 12 | 14 |
| 27.3.1: two disks and two with an app's kept data | 15.5 |
| One disk each of 26.6.2, 26.0, 27.0, 15.6.1, 15.0, 14.6.1, 14.0, 13.6, 13.0, 12.6.1 | 24 |
| The rest: more of 11.3 and 12.0.1 | about 22 |

The first two lines are enough for B. The debug kits beside them are Pedro's and stay.

## On the way down

- **26 to 15:** the libraries for Intel programs are in the same image, so 4 GB more. The images are encrypted; Apple's public key service gives the key, as for 27 today [M].
- **From 15 on** the system insists that the Data volume is encrypted, unless it's told that there's no secure element [O]. B has to follow that.
- **14 and 13:** plain images. Up to 14.0 all programs share their pointer keys. **12:** the libraries lie on the system volume, no cryptexes.
- **11:** with the kernel that we join ourselves. Drawing with the graphics chip on 11.0.1 to 11.3.1 waits for Pedro's decision on 11.4's drivers.

Order: 27.3.1, 26.6.2, 15.6.1, 14.6.1, 13.6, 12.6.1, 11.7.11, then the first build of each.

## The first three tries on the Mac

1. **Build the system volume.** 27.3.1's restore disk in our VM, the system's image beside it, a new disk to write on. Copy, seal, compare the hash with Apple's. *Asks:* do Apple's tools work without Apple's installer around them?
   **Passed [M].** Apple's encrypted system part (11.3 GB) opens to a disk of 14.4 GB with one unsealed volume, so nothing has to be copied: a copy of the file, made 20 GB, is sealed in place. `mtree` sets the times from Apple's list in 10 s, `apfs_sealvolume` seals it in 47 s and finds Apple's signed hash.
   Then it mounts as sealed. With one byte added to one file it refuses, as it should.
2. **Start it.** Our loader hands over the kernel, the trust lists and the seal's hash; Data is new and nearly empty. No window, everything written to the console. *Passes* when the system volume mounts with its seal, launchd starts and a service of the full system answers.
3. **First command, then the desktop.** The three files on the Data volume, our agent as a service, a command's answer; then the login window or, with automatic login, the Finder. *Counts:* time from the start to the first answer, and which services wait for more than a second.

If 2 fails at the disk, the yardstick (A, the same 27.3.1) comes in between.

## Sources

Apple's restore images, by names and sizes (`compat/arm64/restore_facts.py`); our notes on [Apple's start of a VM, the published ways round it and process 1](https://github.com/0rg4n1z4t10n/macos-uvm/tree/claude/apple-silicon-boot-wmwqgu/docs/apple-silicon); [all of macOS on Intel](../full-macos.md); Ambrosia's documents; reports on 27 guests on 26 hosts at [Tart](https://github.com/openai/tart/issues/1261), [Apple's forum](https://developer.apple.com/forums/thread/830118) and [Motionbug](https://motionbug.com/virtualising-macos-27/).
