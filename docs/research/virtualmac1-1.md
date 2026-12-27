# VirtualMac1,1, and what it led to: Apple's own VM kernel in macOS 11.3

Research of 27 December 2026, on Linux only. The start of 11.3 on Pedro's Mac came later the same day.
**Seen** means read by us in Apple's own file, with the scripts in `compat/virtualmac1`. **Said** means a named source says it. **Our guess** has not been tested.

## Verdict

| Use | Verdict |
|---|---|
| macOS 11 on Apple silicon with VirtualMac1,1 | **No.** It is the first name of the VM that became VirtualMac2,1. It exists only in the first macOS 12 betas, never in macOS 11 |
| macOS 11 on Apple silicon at all | **Yes, and better than planned.** macOS **11.3 and 11.3.1** ship Apple's own VM kernel, `kernel.release.vmapple`, and nearly all drivers for it. Our note that macOS 11 has none was wrong. This beats the Transition Kit plan |
| An official way to run macOS on Intel with VirtualMac1,1 | **No.** It is Apple silicon only |
| Any official way on Intel | **Half open.** Since macOS 13 every Intel host has a real Mac firmware for VMs, and any program may start a VM with it. The other half, a "macOS guest" with the SMC chip that macOS asks for, needs an entitlement that Apple keeps for itself. Our own VMM stays the better way |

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

All of this is read in Apple's files of 15 releases, 11.0.1 to 27.3.1 (`firmware.py`, `intel.py`, `vzcode.py`), unless it says otherwise. Nothing was started.

### The firmware was there all along

`VZG11.fd` in Virtualization.framework's resources is **a Mac firmware for Intel VMs**, not a plain PC one. Our earlier note that no firmware for macOS comes with the framework was wrong.

| | |
|---|---|
| Hosts | every release from 13.0 to 27.3.1, none before |
| Its own name | project `MacEFIFirmware_JuniperX64`, model `VZG11`, product `AppleParavirt…` |
| Versions | 1916.40.8 (13.0), 1968.140.7 (13.6), 2020.0.1 (14.0), 2022.140.5 (14.6.1), 2069 (15.0), 2075.140.4 (15.6.1), 2092 (26.0), 2103.160.2 (26.6.2), 2167 (27.3.1) |
| Looks for | `\System\Library\CoreServices\boot.efi`, then `\boot.efi`, then `\EFI\BOOT\BOOTX64.EFI`, and recovery on APFS |
| Drivers | HFS+, APFS (loads the driver from the disk), Apple's partition map and boot policy, Apple's paravirtualized graphics, virtio disk, folder and graphics, NVMe, USB, `FirmwareFeatures` variables |
| From the monitor | ACPI and SMBIOS tables, through "EFI parameter tables" |
| Changes | 14.0 adds a display engine and exFAT, 15.0 a new store for variables, 27.0 drops the old PC interrupt controller |

`VZG21.fd` beside it is the arm64 firmware for Linux guests: no HFS+, no APFS, no `boot.efi`. The board name `VMM-x86_64` isn't written in either; it stands in `PlatformSupport.plist` of 11.5.2 and 12.0 beta 2.

The Intel half is still complete in 27.3.1, a release that no Intel Mac runs.

### The way to a macOS guest, step by step

1. **Platform.** `VZGenericPlatformConfiguration` has a private guest type. It starts as `_VZVirtualMachineGuestTypeLinux` (sent on as 1); `_setGuestType:` also takes `_VZVirtualMachineGuestTypeMacOS` (2). The Intel half alone has the second one.
2. **SMC key.** For a macOS guest the framework opens the host's own SMC and reads the key `OSK0` from it. If that fails: "The host SMC keys are invalid."
3. **Firmware.** `VZEFIBootLoader`, public since macOS 13, private as `_VZEFIBootLoader` in 12. Without another file it takes `VZG11.fd`.
4. **Variables** in an `VZEFIVariableStore`, a flash chip in the VM.
5. **Graphics.** `VZMacGraphicsDeviceConfiguration`, one display, the same class as on Apple silicon.
6. **Storage, network, input.** The usual virtio and USB devices.
7. The framework checks the configuration, then hands it to the helper `com.apple.Virtualization.VirtualMachine`, which checks again and builds the VM. The SMC sits at port 0x300 and holds `osk0` and `osk1`, as in VMware and QEMU.

SMBIOS calls the VM "Apple Virtualization Generic Platform", for either guest.

### Who may do what

The helper reads the entitlements of the program that called it. The framework looks too, but only the helper's answer counts.

| Entitlement | What it opens on an Intel host | Who gets it |
|---|---|---|
| `com.apple.security.virtualization` | VMs at all: Apple's firmware, virtio, USB, Mac graphics with one display | any program, signed by anyone |
| `com.apple.vm.networking` | network that bridges to the host's | on request from Apple |
| `com.apple.private.virtualization` | everything that is "restricted": **the macOS guest type and with it the SMC**, another firmware file, linear framebuffer, more displays, some serial, touch and pointing devices, a debugger's port, own devices | Apple's programs |
| `com.apple.private.virtualization.security-research` (15.0 or later) | in place of the one above for the debugger's port, one kind of serial port and one kind of network. **Not** the macOS guest type | Apple's research tools |
| `….private-vsock`, `….plugin`, `com.apple.private.usb.capture`, `com.apple.private.ggdsw.GPUProcessProtectedContent` | sockets, plugins, whole USB devices, protected video | Apple's programs |

In 12 the EFI boot loader was itself restricted. In 13 it became public, with Apple's firmware only.

A program of ours can carry `com.apple.private.…` only where macOS's check of entitlements is off: System Integrity Protection off **and** the boot argument `amfi_get_out_of_my_way=1` (said, not tried by us).

### So, can it start macOS on an Intel host today?

- **With nothing switched off:** no, as far as we can tell. Apple's firmware should find and start `boot.efi` (our guess), but the VM has no SMC, and macOS doesn't come up without one.
- **With both protections off:** probably (our guess). All parts are there and fit, and nothing else asks for more.
- We found nobody who describes this.

One Intel Mac on 13 to 26 would settle it. **Step 1**, protections on: a small program with `VZEFIBootLoader`, an empty variable store, Mac graphics and a macOS installer's disk; see whether `boot.efi` draws and where it stops. **Step 2**, both protections off: the same with `_setGuestType:` macOS. Not planned while Intel is on hold.

### What it's worth to our own VMM

- **No faster start.** Our direct boot goes without any firmware.
- **A better fallback.** A Mac firmware that reads HFS+ and APFS lies on every Intel host since 13.0. Our VMM could load it from there, in place of edk2 and OpenCore, if it offers the tables that the firmware asks for. Nothing of it may be passed on.
- **Graphics.** The firmware's and macOS's driver for Apple's paravirtualized graphics belong to ParavirtualizedGraphics.framework, which is public. A VMM of our own can offer that device without the private entitlement.
- **The SMC.** Apple does the same as we do: it copies the host's own key.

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
