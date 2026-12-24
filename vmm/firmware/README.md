# Firmware for uvm-vmm

`build-edk2.sh` builds everything on Linux (the edk2 commit is pinned in it).

| File | What it is |
|---|---|
| `BHYVE.fd` | edk2's bhyve platform as it is. |
| `BHYVE-debug.fd` | The same, logging to COM1. |
| `BHYVE-min.fd` | The same without the drivers uvm-vmm has no use for. **The fallback**, see below. Works with any version of the VMM and any device it has. |
| `BHYVE-uvm.fd` | Our own platform, `UvmPkg/`: the fastest, but not usable with the VMM on this branch: its disk port (0xB1D0) is in the VMM of commit 128e6de only. Boots `\EFI\BOOT\BOOTx64.EFI` from the first disk's EFI system partition and does nothing else: no boot menu, no network, no PS/2 or USB. |
| `BHYVE-uvm-prof.fd` | `BHYVE-uvm.fd` that also marks the start and end of every driver on the VMM's timeline. |

    BUILD_ONLY=uvm WORK=/path/to/edk2 OUT=/path/to/out ./build-edk2.sh   # only the last two
    ./fwmarks.py vmm.err /path/to/edk2                                   # table of the timeline marks
    ./fwsize.py BHYVE-uvm.fd /path/to/edk2                               # what is in the image

## The fallback: BHYVE-min

uvm-vmm normally starts Apple's kernel collection itself (`-f kcboot`, `vmm/README.md`). The
firmware path is for what that can't start: a system without a kernel collection it can load, such
as an older macOS, anything else that boots through EFI, or a direct boot that fails. Nothing
switches over by itself yet; whoever starts the VM picks `-f bootrom,BHYVE-min.fd` and a disk with
OpenCore (`vmm/ci/vm-up.sh` without `KCBOOT`, with `FWNAME=BHYVE-min`).

- **RAM:** more than 1 GB. The firmware keeps its page tables and volumes from 1 GB on, out of the
  way of every address boot.efi may pick for the kernel. With 1 GB it dies without a message;
  1,100 MB is the least that was seen to start. `vm-up.sh` refuses `MEM=1G`.
- **A silent start:** the first output comes after 2 to 3 s. Twice on hosted Macs, once with
  BHYVE-min and once with BHYVE, nothing came at all while the VMM ran on (runs 51498685485 and
  51491573145). It never happened in 500 starts in QEMU or 300 of uvm-vmm on KVM; the cause is
  unknown. The rule: no serial output 25 s after the start means stop the VMM and start it again,
  once. `vm-up.sh` does so and keeps `vmm-silent.err` and `vmm-silent.sample` in the VM's folder.
- **Time:** the kernel's first line after 10.9 s and a shell after 28.0 s, against 17.4 and 32.6 s with
  BHYVE (medians of 6 and 5 boots taking turns on one hosted Mac, 4 GB, run 51540482054).

## How BHYVE-uvm saves time

Every VM exit costs, and so does the first touch of every 4 KB of memory. Up to
the first instruction of the boot loader, on the same virtual machine (QEMU
without hardware virtualization, 2 GB, one AHCI disk, `test/run.sh`):

| | BHYVE | BHYVE-min | BHYVE-uvm |
|---|---|---|---|
| port reads and writes | 385,344 | 232,106 | 144 |
| device memory accesses | 2,967 | 1,929 | 10 |
| CPUID, MSRs | 11,612 | 6,696 | 4 |
| memory pages touched | 10,730 | 9,281 | 318 |

On a hosted Mac (i7-8700B, itself a VM), 4 GB of guest RAM, the times from the
VMM's start to the macOS kernel's first line:

| Mac | BHYVE | BHYVE-min | BHYVE-uvm |
|---|---|---|---|
| run 51498685485, `hv_vcpu_run` | 21.9, 21.8, 20.9 s | 14.1, 11.6 s and one start that printed nothing | |
| run 51533892240, `hv_vcpu_run_until` | | 11.5 s | 8.9 s |

boot.efi puts the kernel at one of 256 addresses, picked at random, and gives up
if the firmware uses any of that memory; OpenCore then stops at its menu.
`slidetest.efi` asks for each: BHYVE refuses 10 of the 256 (about 1 boot in 26),
BHYVE-min and BHYVE-uvm none (BHYVE-min also refused those 10 before its memory
moved to 1 GB). Checked in QEMU with 2, 3 and 4 GB of RAM.

Most port reads of the other two are polls of the ACPI PM timer, so their number
follows the machine's speed; the rest doesn't.

- **Clock**: the TSC, with the frequency from CPUID leaf 0x40000010 (else leaf
  0x15, else measured once against the HPET). The tick is the local APIC timer
  every 10 ms (`PcdUvmTimerPeriod`), one exit to acknowledge it; edk2's HPET
  and local APIC timer drivers take 13 and 7. The time of day is read from the
  CMOS clock once and then follows the TSC.
- **No PEI phase and nothing compressed**: the reset vector makes the final page
  tables, SEC describes the memory and starts the DXE core, and the DXE core
  reads its drivers in place from flash. No other processor is started, and
  no MTRR is touched (the kernel does both).
- **Disks**: one write to port 0xB1D0 per transfer, straight into the caller's
  buffer (`UvmBlkDxe`), with the same device paths as edk2's AHCI and
  virtio-blk drivers.
- **PCI**: the VMM has already assigned every BAR, and its ACPI tables describe
  those addresses, so nothing is moved: 64 port accesses to look at 32 slots
  and 6 for each device found.
- **Everything goes to the top of low memory**, so RAM is free from 1 MB up to
  the last 18 MB below that, where edk2's platform sits at 8 MB, in the way of
  the kernel.

## What is in the image, and why

`fwsize.py` lists the sizes (316 KB of drivers, 61 KB of fallback, 8 KB of SEC).

| Module | Bytes | Why it stays |
|---|---|---|
| UvmResetVector, UvmSec | 12,676 | Real mode to the DXE core. |
| DxeCore | 83,484 | UEFI boot services. |
| UvmCpuDxe | 9,012 | Interrupts, tick, `Stall`; reports exceptions on COM1. |
| RuntimeDxe | 16,436 | Lets the OS move the runtime services to virtual addresses. |
| VariableRuntimeDxe | 41,012 | NVRAM, in RAM (64 KB): OpenCore and boot.efi pass boot-args and SIP flags through it. |
| UvmRtcDxe | 12,340 | `GetTime`. |
| ResetSystemRuntimeDxe | 16,436 | Reboot and power-off. |
| MonotonicCounterRuntimeDxe, CapsuleRuntimeDxe, WatchdogTimer, SecurityStubDxe | 29,168 | The DXE core doesn't go on to boot without these protocols. |
| DevicePathDxe | 38,436 | Device paths to and from text; the libraries of most modules, OpenCore's too, look for it. |
| UvmTablesDxe | 2,596 | Copies the VMM's ACPI and SMBIOS tables to memory that the OS is told about. |
| UvmPciDxe | 8,180 | PciIo and PciRootBridgeIo, which the disk and screen drivers and OpenCore use. |
| UvmBlkDxe, DiskIoDxe, PartitionDxe, EnglishDxe, Fat | 51,700 | From disk to files; EnglishDxe compares file names for Fat. |
| UvmConsoleDxe | 4,100 | Text and keys on COM1. |
| UvmFbufDxe | 3,160 | Graphics, when the VM has a framebuffer. |
| UvmBdsDxe | 8,308 | Finds and starts the boot loader. |
| Fallback volume: SataController, AtaAtapiPassThru, AtaBus, VirtioPciDevice, Virtio10, VirtioBlk | 62,504 | Disks under a VMM without port 0xB1D0. Read only when nothing could be started without it. |

Left out on purpose: HII (fonts, forms), the boot menu, block I/O 2, the RNG and
multiprocessor protocols, SMBIOS 3 entry point, ACPI table protocol, NVRAM that
outlives the VM (the bhyve platform doesn't have that either).

## Testing without a Mac

    test/qemu/build.sh /tmp/qemu         # QEMU with uvm-vmm's ports, framebuffer and PCI IDs, and a plugin that counts exits
    test/mkdisk.sh esp.img 64 DIR        # disk with an EFI system partition holding DIR
    test/run.sh BHYVE-uvm.fd OUT 2:ahci:esp.img   # serial.log, vmm.err (marks) and exits.txt in OUT

`run.sh`'s header lists its settings. `uvmtest.efi` (`UvmPkg/UvmTest`), as
`\EFI\BOOT\BOOTx64.EFI`, checks what a boot loader and a kernel use of the
firmware and ends with `UVMTEST done: N failures`. A build with
`build -b DEBUG` logs to COM1 and has the assertions on.
