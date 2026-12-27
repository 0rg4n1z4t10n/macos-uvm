# VirtualMac1,1, and what it led to: Apple's own VM kernel in macOS 11.3

Research of 27 December 2026, on Linux only. The start of 11.3 on Pedro's Mac came later the same day.
**Seen** means read by us in Apple's own file, with the scripts in `compat/virtualmac1`. **Said** means a named source says it. **Our guess** has not been tested.

## Verdict

| Use | Verdict |
|---|---|
| macOS 11 on Apple silicon with VirtualMac1,1 | **No.** It is the first name of the VM that became VirtualMac2,1. It exists only in the first macOS 12 betas, never in macOS 11 |
| macOS 11 on Apple silicon at all | **Yes, and better than planned.** macOS **11.3 and 11.3.1** ship Apple's own VM kernel, `kernel.release.vmapple`, and nearly all drivers for it. Our note that macOS 11 has none was wrong. This beats the Transition Kit plan |
| An official way to run macOS on Intel with VirtualMac1,1 | **No.** It is Apple silicon only |
| Any official way on Intel | **Only private pieces.** The Intel half of Virtualization.framework has a "macOS guest" class and a copy of Apple's SMC chip, behind an entitlement that Apple keeps for itself, without the firmware. Our own VMM stays the better way |

## What VirtualMac1,1 is

| | VirtualMac1,1 | VirtualMac2,1 | Evidence |
|---|---|---|---|
| Board | `VMA1AP` | `VMA2MACOSAP` | Seen, device trees of 12.0 beta 1 |
| Target | `VMA1` | `VMA2MACOS` | Seen, same |
| Platform | `vmapple1` | `vmapple2` | Seen, `Restore.plist` |
| Chip id | **`0x8103`, the M1's** | `0xFE00`, its own | Seen, `BuildManifest.plist` |
| Board id | `0xF8` | `0x20` | Seen, same |
| Boot loaders | `iBoot.vma1`, `LLB.vma1`, `iBEC.vma1`, `iBSS.vma1` | the same with `vma2` | Seen; the pairs have the same size |
| Boot ROM | `AVPBooter.vmapple1.bin` | `AVPBooter.vmapple2.bin` | Seen, 12.0 betas 2 to 4 |
| Kernel | `kernelcache.release.vma1` | the same file | Seen |
| Devices | | the same | Seen: of 817 values in each tree, five differ: model, compatible names, target, product id, build time |

So both are one machine. The first one borrowed the M1's chip id, the second got a chip id of its own. **Our guess** at the reason: signatures for VMs should not count for real M1 Macs.

Some names of the first one live on in every later VM: `arm-io,vmapple1`, `pcie,vmapple1`, `gic,vmapple1` and `VMA1_BUTTONS`. That's why a search for "vmapple1" finds more than there is.

### When

| Build | VirtualMac1,1 |
|---|---|
| macOS 11, all versions and betas looked at | nothing |
| 12.0 beta 1 (21A5248p, 7 June 2021), the whole update | **complete**: boot loaders, device tree, a signed ticket (`apticket.vma1ap.im4m`), kernel |
| 12.0 beta 2 (21A5268h) to beta 4 (21A5294g) | the boot ROM on the host's disk, and the kernel's name; no longer a product to install |
| 12.0 beta 5 (21A5304g) and later | gone; the kernel is called `vma2`. The name `AVPBooter.vmapple1` still stands in the helper program of a macOS 27 host, without its file (said: tmc/cove) |

Looked through: 148 restore images (11.0 beta 4 to 27.3.1) and 335 whole updates, 350 builds together. Beta 1 had no restore image. The Apple Wiki says that Apple's server signs nothing for VirtualMac1,1, so
Apple's framework can't install it today. Zhuowei Zhang's demo of June 2021 chose between the two with `PlatformVersion` 1 or 2 in the hardware model.

## macOS 11.3 has a VM kernel

Found while looking for the drivers. It isn't in the boot files of the image, where we had looked, but on the system disk, in `/System/Library/Kernels`.

| macOS | Kernel for VMs | Platform and interrupt drivers for VMs, Apple silicon |
|---|---|---|
| 11.0 beta 4 to 11.2.3 | no | no |
| 11.3 beta 1 and 2 | no | interrupts only |
| **11.3 (20E232), 11.3.1 (20E241)** | **yes** | **yes** |
| 11.4 to 11.6 | no | yes |
| 12.0 beta 2 and later | yes | yes |

- **It is a real release kernel** (seen): `Darwin Kernel Version 20.4.0 ... xnu-7195.101.1~3/RELEASE_ARM64_VMAPPLE`, 12.2 MB, arm64e. 11.3.1's is `7195.101.2~1`.
- **It makes the same calls out of the VM as 12.0.1's kernel**, 18 of them, in the same groups (seen). Those are the places that our loader changes in 12 to 27, so it should know this kernel too; not run on it yet.
- **The drivers are there** (seen): of the 190 parts of the first VM kernel collection, 12.0 beta 1's, 11.3 has 182 on its disk, all built for Apple silicon. The eight missing ones:
  `AppleAudioClockLibs`, `AppleEncryptedArchive`, `AppleIISController`, `AppleOLYHAL`, `AppleSerialShim`, `AppleVPBootPolicy`, `UVCService`, `lifs`. **Our guess:** none of them is needed to start.
- **It waits for the same machine** (seen): `AppleVirtualPlatformARM`, `arm-io,vmapple1`, `pcie,vmapple1`, `ARM,gicv3`, `ARM,psci`, `ARM,pl031`; virtio disk, network, console, input, sound, shared folders **and vsock**, our command channel.
  Paravirtualized graphics too. Not in 11.3, but from 11.4 on: the VM's power button and virtio USB.
- **Apple didn't mean it to be used** (our guess): nothing in 11.3 starts it, and 11.4 took the kernel out again and left the drivers.

**It starts** (seen, 27 December 2026, 16:46Z, Pedro's M5 Max, three starts of our boot test): Apple's kernel of 11.3, joined with 11.3's own drivers by our linker, on a device tree of our own and 11.3's own recovery disk in memory, runs up to Apple's launchd and the recovery's restore program. One processor, first program after 0.13 s with all messages on the serial port. The three starts:

| Start | Got to | What was missing |
|---|---|---|
| 1 | interrupt driver, 98 ms | `gicr-cpu-phys-id-list` at the interrupt controller: which processor each of its parts belongs to. Later releases don't ask for it |
| 2 | recovery disk mounted | the compressor asks for 16 times the memory in kernel addresses, as macOS does, but this kernel has only an iPhone kernel's 112 GB of them. `vm_compression_limit=131072` sets 2 GB |
| 3 | launchd, `restored_external` | |

Then our own agent on the same disk (seen, Apple silicon thread's log): **20 of 20 starts answer their first command after 120 to 130 ms**, with 1, 2, 4 and 8 processors, five starts each.

One more difference to later releases: 11.3's driver gives a PCI device the interrupt 32 + device number, always. Later ones read the first number from the tree (`interrupt-base`).

### And 11.4 to 11.7?

Apple's public kernel source has the VM's part from 11.4 on (`pexpert/pexpert/arm64/VMAPPLE.h`, tags xnu-7195.121.3 and 141.2; not in 11.3's). It isn't in the list of machines there, so the build files need a few lines.
Others build and start this kernel from source for 12.5 and later (said: blacktop/darwin-xnu-build), and the headers that 11.5's source lacks are nearly the same as in 12.5's. That would be our own kernel, so only if 11.3 isn't enough.

## Intel

Seen in Virtualization.framework's helper program, which has an Intel and an Apple silicon half:

| Host | Intel half only |
|---|---|
| 11.0.1, 11.2.3 | start from an EFI firmware file (private then), Linux, PC devices |
| 11.3 beta 1 on, still in 14.6.1 | **`apple.smc`**, the chip that macOS asks for on Intel Macs |
| 12.0 beta 2 | the class **`_VZVirtualMachineGuestTypeMacOS`**, on Intel only. Apple's public SDK 12.0 lists it for `x86_64-macos` alone |
| 12.0.1 on | `avp.paravirtualized-graphics-gpu-pci`, Apple's graphics for a VM |

The board of such a VM is `VMM-x86_64` (seen in `PlatformSupport.plist` of 11.5.2 and 12.0 beta 2), not a VirtualMac name. Apple's documentation supports macOS guests on Apple silicon only.

**Why it doesn't help us:**

- The helper refuses "restricted devices" without `com.apple.private.virtualization`, which only Apple's programs may carry unless a Mac's protections are off. Zhuowei Zhang could sign with it in June 2021; whether that works on a current macOS we don't know.
- No firmware for macOS comes with it. Hosts such as 13.6 and 14 ship `VZG11.fd` and `VZG21.fd`; we didn't look inside.
- Our VMM starts macOS 10.9 to 26 on Intel with the public entitlement.

macOS 15 and later weren't looked at for this part.

## Pedro's list of names

| Name | Found? | Where |
|---|---|---|
| VMA1AP | **yes** | device tree, manifest, `Restore.plist`, ticket of 12.0 beta 1 |
| vmapple1 | **yes** | platform name there; also names of devices in all VM drivers since 11.3 |
| DeviceTree.vma1ap.im4p | **yes** | 12.0 beta 1's whole update only |
| AVPBooter.vmapple1.bin | **yes** | Virtualization.framework in 12.0 betas 2 to 4 |
| vmapple | **yes** | the kernel's own name, `kernel.release.vmapple`; the entitlement `com.apple.private.hypervisor.vmapple` |
| VMA1MACOSAP, DeviceTree.vma1macosap.im4p | no | |
| VMAMACOSAP, VMAAP, DeviceTree.vmamacosap.im4p, DeviceTree.vmaap.im4p | no | |
| AVPBooter.vmapple.bin | no | |
| AVPSEPBooter.vmapple1.bin, AVPSEPBooter.vmapple.bin | no | Apple's only one we know of is `AVPSEPBooter.vresearch1.bin`, for its research VMs (said: vphone-cli, tmc/cove) |
| VirtualMac2,3, VMAC300AP | not in public images | said: AppleDB, marked internal |

"No" means: in no file name, manifest or `Restore.plist` of the images and updates above, nor in GitHub's code search. Inside programs we searched two builds, 11.5.2 and 12.0 beta 2, as plain and as UTF-16 text: Virtualization, Hypervisor,
ParavirtualizedGraphics, MobileDevice, CoreTypes, the installer and update frameworks, `bputil`, `kmutil`, `bless`, firmware folders. The shared library cache was searched for Virtualization.framework only.

## How it was started

With files of macOS 11.3 only, so no releases are mixed (`fetch11.m` does the first step on the Mac itself, 92 MB from Apple's server):

1. Our own linker (`compat/virtualmac1/join.c`) joins `kernel.release.vmapple` with 193 of 11.3's drivers into a collection. **Seen:** for the M1's kernel of 11.3 it makes what Apple made, 65,500,222 bytes of code and data in 343 parts, none different. One driver, `AppleVPKeyStore`, asks for seven names that 11.3 doesn't offer, all for certificates from Apple's servers; they fail with an error instead.
2. Our loader starts it with the device tree of a VirtualMac2,1 and 11.3's own recovery disk in memory.

Compared with the Transition Kit's kernel it needs no new interrupt controller, serial port or lock registers in our monitor, it has virtio and vsock, and it is made to run in a VM. What it can't do: any other macOS 11 than 11.3 and 11.3.1.

## Open

- 11.3's NVRAM: its driver waits for a node `nvram,vmapple1` and needs no registers.
- Apple's debug kit for 11.3 may hold the same kernel with symbols. Dortania's mirror of the kits doesn't have it: its list (226 kits, read 27 December 2026) starts at macOS 13.0, and nothing of macOS 11 or 12 is in it (seen). From 13.0 on every kit has the VM kernel three times: release, development and kasan. A 11.3 kit needs a developer sign-in or another copy.
- The disk of 12.0 beta 1 wasn't read, only its boot files. The 11.3 betas 3 and later weren't looked at for the kernel.

## Thanks

Read, nothing copied: [Apple's dyld source](https://github.com/apple-oss-distributions/dyld), which shows how a kernel and its drivers are laid out in one file; [Dortania's KdkSupportPkg](https://github.com/dortania/KdkSupportPkg); [The Apple Wiki](https://theapplewiki.com/wiki/VirtualMac2,1), which said that a device tree exists; [blacktop's list of 12.0 beta 1](https://gist.github.com/blacktop/c480ec1eeb87767e714e054f78128c42) and his
[darwin-xnu-build](https://github.com/blacktop/darwin-xnu-build); [Zhuowei Zhang's VirtualizationDemo](https://github.com/zhuowei/VirtualizationDemo); [macOSdb](https://github.com/starhaven-io/macOSdb) for the kernels' names and the addresses of beta images;
[AppleDB](https://github.com/littlebyteorg/appledb) for the updates' addresses; [OpenCore Legacy Patcher](https://github.com/dortania/OpenCore-Legacy-Patcher), which knew `vma1` in 2021; [tmc/cove](https://github.com/tmc/cove);
[vphone-cli](https://github.com/Lakr233/vphone-cli); [Steven Michaud](https://gist.github.com/steven-michaud/16cff5628850799e428a2f2c56029677) on `kmutil` and VM kernels; a [copy of SDK 12.0's stubs](https://github.com/hexops-graveyard/sdk-macos-12.0);
[Apple's XNU source](https://github.com/apple-oss-distributions/xnu) and APFS reference; Apple's [Virtualization documentation](https://developer.apple.com/documentation/virtualization).
