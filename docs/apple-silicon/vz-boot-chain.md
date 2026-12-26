# Virtualization.framework (VZ) macOS guest on Apple silicon, from start() to the kernel

Research date 2026-12-24. **[V]** = read in the cited source. **[I]** = inferred, basis given.
Reading caveat: WebFetch returns a small model's extract of each page, not the raw file. Names and numbers below come from
those extracts; anything about to be coded against should be re-read in the raw source. GitHub was rate-limited for some
PR/issue pages (listed at the end), and nothing here was run on a Mac.

## 0. Surprises (they change docs/boot-time.md)

- **[V] There is now open-source firmware that boots Apple's real macOS on Apple silicon with neither AVPBooter nor iBoot:**
  Ambrosia (steelbrain, "GPL-2.0-or-later OR LGPL-3.0-or-later"). It runs on QEMU's `vmapple` machine under HVF, tested
  guests 12.6, 13.6, 14.6.1, 15.6.1, 26.6.2, 27.0.1, 27.2.1, **with guest SIP still enabled**; SSH answers "about 10 to 25
  seconds after QEMU starts" with a stock guest. It checks no signatures, takes our boot-args, byte-patches the kernel
  collection and injects kexts without Reduced Security.
  https://github.com/steelbrain/ambrosia , docs/configuration.md, docs/boot-process.md
- So these lines in docs/boot-time.md are true for VZ only, no longer in general: "custom kernels ... can't boot in macOS
  guests", "no boot-args", "Not possible: booting real macOS ... without AVPBooter/iBoot" (that line says "through VZ"),
  and option 3's "months of work". [I, from the above]
- **[V] HVF with only the public `com.apple.security.hypervisor` entitlement, host SIP fully on, can boot an Apple
  kernel in well under a second:** vphone-cli's `vphone-hv`, iPadOS 27.0.1 guest, no ROM: `fw_load` 36.39 ms and `launchd`
  354.92 ms on an M5 Pro (M3 Ultra 36.03/358.09, M6 42.60/293.88, M4 661.33 first fill/956.50). The page does not define the
  two columns; "launchd = time to launchd" is a reading. Its own agent still answers only after 9-15 s, so userland dominates.
  https://lakr233.github.io/vphone-cli/research/Host/cross_silicon_benchmark_and_static_translation.html
- **[V] The useful VZ boot hooks (custom ROM, DFU, stop in iBoot, GDB) need `com.apple.private.virtualization`**, which means
  AMFI/SIP weakened on the host. That is a non-starter on an ordinary user's Mac [I].

## 1. Stages and cost

| Stage | What it does | Published time |
|---|---|---|
| App → `com.apple.Virtualization.VirtualMachine.xpc` | Service process starts, checks entitlements | ~0.3 s after the start request [V, EL 2023] |
| Device setup (ParavirtualizedGraphics, EventTap, audio, USB, net) | Metal renderer, `PGDisplay` created | 0.5-0.66 s [V, EL 2023] |
| AVPBooter → LLB/iBootStage1 (aux storage) → iBootStage2 (guest Preboot) → kernelcache | see below | "within 2-3 s" for the whole pre-boot, no split published [V, EL 2023] |
| Kernel first log line | `kprintf initialized`, `RELEASE_ARM64_VMAPPLE` | 0.578 s after the log's boot marker (macOS 12.4) [V, EL 2022] |
| CPUs up, virtio | four cores online | 0.652 s [V, EL 2022] |

EL 2023 = https://eclecticlight.co/2023/10/21/what-happens-when-you-run-a-macos-vm-on-apple-silicon/ ;
EL 2022 = https://eclecticlight.co/2022/07/12/virtualisation-on-apple-silicon-macs-3-configuration-vm-and-boot/

- **[V] AVPBooter** (`AVPBooter.vmapple2.bin`, in Virtualization.framework's Resources, unencrypted): stage 0. Validates and
  starts stage 1, or enters DFU. **LLB/iBootStage1**: img4 in `AuxiliaryStorage`, active and inactive copies (HUFA headers).
  **iBootStage2**: `iBoot.img4` from the guest's Preboot; renamed "mBoot" and LZFSE-compressed on macOS 27.
  https://gist.github.com/steven-michaud/fda019a4ae2df3a9295409053a53a65c (gist and its comments)
- **[V] Banners** on the PL011: "Supervisor iBootStage1 for vma2", "iBootStage2 for vma2", "End of iBootStage2 serial output."
  They carry no timestamps. https://gist.github.com/nick-botticelli/d9ded6771b514a86ad4286a854fdd457
- **[V] What iBoot must do before the kernel** (from Ambrosia's replacement): read NVRAM and LocalPolicy
  (`/G/LocalPolicy/<hash>.img4` on the iBoot System Container), read `/G/boot/active` → manifest hash H, load
  `/G/boot/<H>/System/Library/Caches/com.apple.kernelcaches/kernelcache` (IM4P, LZFSE or stored), `StaticTrustCache.img4`,
  `BaseSystemTrustCache.img4`, `root_hash.img4`, fill the device tree, write `boot_args` (rev 3, ver 2), jump at EL1 with
  MMU off. For 27.0.1: 412 disk requests, 27.5 MB read; kernel collection 216 entries, 0x4dac000 bytes (81 MB) unpacked.
  docs/boot-process.md, docs/internals/replacing-iboot.md in the Ambrosia repo
  - [I] 27.5 MB of reads plus one LZFSE unpack of 81 MB is tens to ~200 ms of real work, so most of VZ's 2-3 s pre-boot is
    service start, two signature-checking loaders and small synchronous reads, not necessary work.
- **[V] LocalPolicy**: `sip0` SIP bits, `sip1` allow SSV root-hash failure, `sip2` don't lock CTRR, **`sip3` = iBoot does not
  enforce its built-in allow list for the boot-args NVRAM variable**, `smb1` custom kernel collection, `smb2` AuxKC.
  sip0-sip3 and smb1/smb2 change only in 1TR. https://support.apple.com/guide/security/secc745a0845/web
- **[V] Guest SEP side**: VMs use `AppleVPBootPolicy.kext` (plus `AppleVPCredentialManager`, `AppleVPKeyStore`); its SEP command 38
  (`_command_get_oic`) always returns 3, and bputil/kmutil can't configure custom or auxiliary KCs.
  https://khronokernel.com/macos/2023/08/18/AS-VM-SERIAL.html
- **[V] Aux KCs can work in VZ guests, but only with patched host firmware:** patch the DGST check in AVPBooter, stage 1, stage 2 and
  the kernelcache, and nop `_validate_acm_context()` in `AppleVPBootPolicy`. Reported working on 12-15, 26, 27.0 and 27.2.1. Host needs
  SIP and authenticated-root off (a commenter used a union mount instead of a modified system snapshot). Same gist.
- **What can be skipped on the supported path:** nothing in the chain. Configurable: device list (audio, extra USB, clipboard off),
  RAM and CPU count, aux storage content, disk contents. [I: no public or SPI option found that shortens iBoot]

## 2. Private interfaces

Names below are from tmc/apple's generated bindings (each marked "SPI: undocumented"), cross-checked with super-tart.
https://pkg.go.dev/github.com/tmc/apple/private/virtualization and the `.gen.go` files under
https://raw.githubusercontent.com/tmc/apple/main/private/virtualization/

| Class | Selectors | Needs `com.apple.private.virtualization`? |
|---|---|---|
| `VZMacOSVirtualMachineStartOptions` (public class, private methods; no `_VZMac...` class seen) | `_setForceDFU:`, `_setStopInIBootStage1:`, `_setStopInIBootStage2:` + getters; super-tart also calls `_setPanicAction:`, `_setFatalErrorAction:` | Yes [V: Virtual-iBoot-Fun "the most interesting functions will be restricted" without it; super-tart needs SIP/AMFI off "for required entitlement"]. Neither says which selector is gated |
| `VZMacOSBootLoader` | `_setROMURL:`, `_romURL` | Yes [V, same two sources] |
| `VZVirtualMachineConfiguration` | `_setDebugStub:`, `_setPanicAction:`, `_setPanicDevice:`, `_setFatalErrorAction:`, `_setRestartAction:`, `_setCoprocessors:`, `_setCustomMMIODevices:`, `_setCustomVirtioDevices:`, `_setCPUEmulator:`, `_setMemoryOvercommitmentAllowed:`, `_setTestIgnoreEntitlementChecks:` | Mostly unknown. `_setTestIgnoreEntitlementChecks:` is probably client-side only: the check is in the XPC service [I] |
| `_VZGDBDebugStubConfiguration(port:)` | `port`, `listensOnAllNetworkInterfaces` | Yes [V: Code-Hex wiki; Saagar Jha had to fake `xpc_connection_copy_entitlement_value` in the service] |
| `_VZPL011SerialPortConfiguration` | `init` | Not settled. Exists on macOS 13 [V]; super-tart has it only in a commented-out block [V] |
| `_VZPvPanicDeviceConfiguration` | `init` | Unknown; super-tart: needed on macOS 14+ when a panic action is set [V] |
| `_VZVNCServer`, `_VZVNCAuthenticationSecurityConfiguration`, `_VZVNCNoSecuritySecurityConfiguration` | `initWithPort:queue:securityConfiguration:`, `start`, `stop` | **No** [I, strong: Tart calls them and its production entitlements are only `com.apple.security.virtualization` + `com.apple.vm.networking`]. Crash reports with it on macOS 27 hosts exist (tart 1382, title only) |
| `VZMacAuxiliaryStorage` | `_allNVRAMVariablesWithError:`, `_allNVRAMVariablesInPartition:error:`, `_allNVRAMDataVariables...`, `_valueForNVRAMVariableNamed:error:`, `_setValue:forNVRAMVariableNamed:error:`, `_dataValueForNVRAMVariableNamed:error:`, `_setDataValue:forNVRAMVariableNamed:error:`, `_removeNVRAMVariableNamed:error:`, `_initializeUIDKeyWithWrappingKey:error:` | Unknown, likely no: they act on a file in-process [I] |
| `_VZMacHardwareModelDescriptor` → `+[VZMacHardwareModel _hardwareModelWithDescriptor:]` | `setPlatformVersion:`, `setBoardID:`, `setISA:`, `setVariantID:variantName:`, `setMinimumSupportedHostOSVersion:` | Yes for non-default platforms (vphone PV=3, board 0x90, ISA 2) [V, vphone sources] |
| `_VZSEPCoprocessorConfiguration`, `_VZSEPStorage` | `romBinaryURL`, `storage`, `debugStub` | Yes in practice (vphone) [V] |
| `_VZBinaryBootLoader`, `_VZBinaryBootLoaderSegment` | `initWithSegments:entryPointAddress:`, `initWithBinaryURL:loadAddress:` | Unknown on Apple silicon; nobody found using it there |
| `_VZMacOSBootLoaderGuestTraceEvent` | `status`, `data0..2` | The only boot-progress-like type found; how to subscribe is unknown |

- **[V] What the private entitlement costs:** amfid "will not accept Apple-private entitlements on an ad-hoc signature"; the process is
  killed at launch (SIGKILL). Ways people use it: SIP off + boot-arg `amfi_get_out_of_my_way=1` (or `amfi=0x80`); or SIP
  `enabled --without debug` + `amfidont`, a per-binary allow list driving amfid through LLDB. A Developer ID can't carry it
  either: restricted entitlements need an Apple-issued profile [I].
  https://lakr233.github.io/vphone-cli/research/Host/host_binary_split.html , khronokernel (above),
  https://github.com/NyanSatan/Virtual-iBoot-Fun
- **[V] The service's refusal message:** "FATAL: Unable to create a virtual machine with restricted devices." khronokernel (above)
- **boot-args from the host:** the setter exists, and MacVisor ships it (`mvz nvram <vm> set <name> <value>`), but its docs say
  "`nvram` doesn't work on macOS 27. Set boot-args in recoveryOS instead", host or guest not stated.
  https://scaleninja.com/docs/macvisor/cli/ [V]. So it plausibly works on the owner's 26.7.2 host [I]. Without `sip3` in the guest's
  LocalPolicy, iBoot still filters what it passes on [V, Apple]; `bputil --disable-boot-args-restriction` in the guest's
  recovery sets it [V for the command, khronokernel; in a VM, I].

## 3. Recovery, DFU, restore ramdisk

- **[V] Paired recovery** is on the Recovery volume of the macOS container, not in the iBoot System Container (that volume's
  "Recovery" is empty): "iBoot2, firmwares, Darwin kernelcache, ramdisk image", 939 MB used on a stock Mac. Root is
  `usr/standalone/firmware/arm64eBaseSystem.dmg`, "rootfs ramdisk image (GPT disk image with a single APFS container with a single volume)". Its own
  `<hash>.recovery.img4` policy. https://asahilinux.org/docs/platform/stock-partition-layout/ (early macOS 11-12 era; no 26.x size found)
- **[V] Time to be up (VZ, 27.0.1 guest):** recovery run started at 2 s, Startup Options "about 15 s later"; the same guest's normal boot
  had the agent answering in 15 s. So **recovery is not faster than a stock boot to an agent.** https://github.com/osmates/osmates/pull/428
- **[V] No sshd, no DHCP lease in recovery;** others type into it through `_VZVNCServer` plus an RFB client (`csrutil disable`,
  `csrutil authenticated-root disable`). Recovery ignores the ACPI-style stop, so kill it.
  https://github.com/DynacomSolutions/macOS-vz-kubelet/pull/23 , osmates PR
- **Running our process in recovery under VZ: no** [I]: BaseSystem has its own signed root hash (`base_system_root_hash.img4`) and
  trust cache, and iBoot checks both; no `sip1` equivalent for recovery was found. The Intel trick (edit BaseSystem, own init) needs our own firmware.
- **[V] Restore ramdisk through DFU:** log of a vma2 restore: iBootStage1 "aborting autoboot due to remote boot", iBootStage2 "aborting autoboot due to
  tethered restore", ramdisk 0x9b95e00 (163 MB), `boot-args = rd=md0 nand-enable-reformat=1 -progress -restore serial=3 debug=0x14e`,
  HFS root `arm64eCustomerRamDisk` on md0, `/sbin/launchd`. (nick-botticelli gist, macOS 12.0.1)
  - VZMacOSInstaller does the same through DFU inside the framework, no private entitlement for the app [I]. A **modified** ramdisk needs
    patched AVPBooter + stages (vma2pwn: replace the VM's AVPBooter copy, `--force-dfu`) [V, https://github.com/nick-botticelli/vma2pwn],
    so the private entitlement again. DFU also needs a USB upload at every boot: bad for cold start [I].
- **With our own firmware (Ambrosia-like, HVF) both become possible in principle** [I]: it verifies nothing, `rd=md0` and trust caches are data
  we supply. Ambrosia itself says it does not boot recoveryOS and has no ramdisk key [V], so this is code to write.

## 4. Linux under VZ (apple/container) and XNU through VZLinuxBootLoader

- **[V] Apple's recipe:** `VZLinuxBootLoader(kernelURL:)` + command line, no firmware; one monolithic kernel with modules off (`# CONFIG_MODULES is not set`),
  virtio built in; root is a small ext4 with `vminitd` as PID 1 serving gRPC on vsock; `waitForAgent` over vsock; defaults 4 CPUs and 1 GiB;
  only entropy, vsock, serial, net, block, virtiofs devices. "sub-second start times". README and
  `Sources/Containerization/VZVirtualMachineInstance.swift`, `kernel/config-arm64` in apple/containerization.
  The config is trimmed, not tiny: ACPI and PCI are on, HZ=250.
- **What a macOS guest can copy:** few devices, small RAM, one early vsock agent instead of SSH/DHCP, minimal PID 1 or minimal launchd set, no login.
  **Can't copy under VZ:** no-firmware boot, own kernel, own command line, no graphics device. **Can copy under our own HVF VMM:** all four,
  except graphics is still needed for WindowServer jobs (Ambrosia: headless guest reaches SSH, login session never starts [V]).
- **Can VZLinuxBootLoader load XNU? Yes, wrapped.** [V] KidoDarwin's `loader/`: "QEMU and Virtualization.framework boot it like a Linux
  kernel, and it starts XNU". docs/upstream.md: the loader is PureDarwin's xnu-loader (commit 2e0ccce + two commits), built as an **arm64 Linux `Image`**
  and an EFI app; the output is `kernel`, `initrd.cpio`, `disk.img`. So VZ sees a Linux Image, passes the FDT in x0, and the shim builds XNU `boot_args`
  and an Apple-style device tree [I for this last step; the shim's source wasn't readable].
  - XNU changes needed for VZ's generic (Linux) machine [V, upstream.md]: a VIRT platform with `PDArmPlatformExpert`/`PDArmGIC` (trust the FDT's GICv3, SPIs in
    Group 1), no fixed panic-log region, PCI ECAM and window from the device tree, `pmap` fixes, virtio-net MTU, power off after panic.
  - Boot "in around a second" [V]. **Apple's own macOS kernelcache can't take this route** [I]: it is built for the vmapple machine
    (avp-* device-tree nodes) while VZLinuxBootLoader goes with the generic platform, and it hits the PAC calls below.

## 5. The path that opened up: Apple's macOS on our own HVF VMM

- **[V] Command:** `qemu-system-aarch64 -accel hvf,kernel-irqchip=on -M vmapple,uuid=$ECID -m 8192M -smp 4 -bios ambrosia.bin` with aux (first 16 KiB trimmed)
  and disk given twice (pflash + `vmapple-virtio-blk-pci`), `-display none`. docs/running.md
- **[V] Config:** `BootArgs` (607 bytes on 12.6/13.6, 1024 later), `CsrActiveConfig` (`0x7f` = SIP off for that boot, no recovery trip), `Kernel.Patch`
  (Identifier/Find/Replace/Count/Expect), `Kernel.Add` kexts, `Kernel.Redirect`. docs/configuration.md
- **[V] Why AVPBooter+iBoot alone fail there:** since macOS 14 the kernel spins on PAC `hvc #0` calls 0xC1000000-0xC10000FF that public HVF refuses;
  19 `cbnz x0, .` sites must be nop'd. "The kernel and every process then share the firmware's one set of keys." docs/machine.md and
  https://gist.github.com/steelbrain/c50a281d8f10154ef7e38f4863fc89df
- **[V] Other needs:** stock QEMU isn't enough: RAM at 4 GiB, `avp-rtc` at 0x30240000, DMA doorbell, instruction emulation for ISV=0 aborts.
  No SEP: APFS on 15+ panics without `DoNotUseSEP` under iBoot, but not under Ambrosia. `avp-sealed-registers` must stay in the tree. Install the guest with VZ first.
- **[V] Timing elsewhere:** QEMU vmapple + Ambrosia 0.1.3, 27.2.1 on Linux/KVM: kernel entry **2.22 s**, login window 56.2 s on an NFS disk.
  https://joshuawarren.com/blog/macos-27-gpu-vm-t3-code-omarchy-apple-silicon/ . reims-vgpu's docs: SSH 9-10 s on Linux hosts.
- [I] 2.22 s for the firmware is unoptimised (412 small reads, LZFSE). A VMM that maps a pre-unpacked, pre-patched kernel collection and enters it directly
  should cost tens of ms, as vphone-hv's 36 ms does. Licence note: Ambrosia is GPL/LGPL, QEMU GPL-2.0; reuse in our PKG means honouring those.
- [I] Apple's macOS licence terms and the two-VM allowance apply whatever VMM is used; whether non-Apple firmware sits within them is the owner's call.

## Open questions only a test on a Mac can answer

1. Split of VZ's pre-boot on the M5 Max: XPC start, AVPBooter, stage 1, stage 2, kernel entry. No source publishes it.
2. Does `_setValue:forNVRAMVariableNamed:@"boot-args"` work on 26.7.2 with an ordinary signature, and which boot-args survive with and without `sip3`?
3. Does a `_VZPL011SerialPortConfiguration` or `_VZPvPanicDeviceConfiguration` trip the entitlement check?
4. Can `_VZMacOSBootLoaderGuestTraceEvent` be observed without the private entitlement? It would answer 1 for free.
5. Ambrosia + patched QEMU on an M5 Max / 26.7.2 (published HVF tests: M3 Max): kernel entry, launchd and SSH times, stock and trimmed guest.
6. Does macOS userland (Xcode, codesign, Simulator) behave with shared PAC keys and no SEP? Keychain signing especially.
7. Does `_VZBinaryBootLoader` work on Apple silicon with the public entitlement?
8. Recovery under VZ: time to its first userspace process rather than to Startup Options.

## What this means for boot time

- **VZ floor [I]:** ~0.3-0.5 s service + devices, ~1.5-2.5 s firmware, ~0.6-1 s kernel to launchd: roughly 2.5-4 s before any of our code runs.
  Nothing on the supported path shortens the firmware. A 3 s total under VZ is therefore at best borderline.
- **HVF floor [I]:** direct load of a pre-unpacked kernel, ~0.1 s, plus ~0.3-0.9 s to launchd (vphone-hv numbers, iPadOS not macOS). That leaves ~2 s of the
  3 s budget for userland, with boot-args, own PID 1, SIP flags and kernel patches under our control, as on Intel.
- **Recovery on Apple silicon is not the shortcut it is on Intel:** measured no faster than a stock boot under VZ, and not modifiable there.
- **Suggested order:** (a) measure 1-2 on VZ; (b) time Ambrosia + QEMU with a trimmed guest as go/no-go; (c) if it holds, give uvm-vmm an arm64 HVF back end
  that loads the kernel directly. Keep VZ as the supported fallback and for installing guests.

## Not read

vphone-cli PR 613 ("Stop writing boot-args the guest never reads", bears on question 2), 0xJacky/vphone-cli PR 5, OpenAVB PR 1, kernova issues 132 and 278
(all: GitHub fetch rate limit); kido-sh/darwin `loader/` directory (robots) and its source files (paths not found); Ambrosia's HVF how-to.
