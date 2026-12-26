# Docker, Podman, Colima, Apple `container` and the Android emulator inside the macOS guest

25 December 2026. Marks: **[S]** sourced (link), **[C]** read in our code, **[E]** my estimate or inference. Nothing here was run on a Mac.
Code paths are under `vmm/hv/src` of `project-thread-zzi2w0` at 242f74c. "HV" = Hypervisor.framework, "VZ" = Virtualization.framework.

## Verdict

| Tool in the guest | Intel host | Apple silicon host (M5 Max too) | Best alternative |
| --- | --- | --- | --- |
| Docker Desktop | No today. Works only with large work on our VMM (emulated VMX) | No | Docker's Mac client in the guest, `dockerd` in a sibling Linux VM |
| Podman (`podman machine`) | Same; Podman 6 has no Intel Mac installer | No | `podman` with `CONTAINER_HOST` to the sibling VM |
| Colima / Lima | Same with acceleration. QEMU without acceleration should start, slowly [E] | No with acceleration. Slow QEMU as on Intel [E] | Same sibling VM; Colima itself isn't needed |
| Apple `container` | No, never: Apple silicon only | No | `container` on the host, or the sibling VM |
| Android emulator, accelerated | Same as Docker Desktop | No | Emulator on the host, `adb` in the guest |
| Android emulator, `-accel off` | Should start; minutes to boot [E] | Unproven | Emulator on the host, or redroid in the sibling VM |
| Docker / Podman clients | Should work [E] | Should work [E] | - |
| Android SDK, Gradle, lint, unit tests, `adb` | Should work once Java runs [E] | Should work once Java runs [E] | - |

**Recommendation [E]:** don't build nested VMX. Let `uvm` start one small Linux VM next to the macOS VM and pass its sockets into the guest. One
design covers Docker, Podman, Testcontainers and redroid on both kinds of host.

## 1. Intel host

### What our VMM does today
- CPUID leaf 1 clears ECX.VMX: `lib/vmm/x86.c:239-243` ("Don't expose VMX, SpeedStep, TME or SMX capability"). [C]
- VMCS shadowing is on the list of controls we force off: `lib/vmm/intel/vmx.c:101`. [C]
- The VMX exits (VMXON, VMLAUNCH, VMREAD, INVEPT, VMCALL ...) have names for the log only (`vmx.c:335-354`). In the exit switch they reach `default:`
  (`vmx.c:2211-2213`), become `VM_EXITCODE_VMX` (`vmx.c:2231-2239`), and `vmexit_vmx` returns `VMEXIT_ABORT` (`hyperkit.c:485-499`): the VM ends. [C]
- MSR 0x3A (FEATURE_CONTROL) and the VMX capability MSRs 0x480 and up aren't in `vmx_rdmsr` (`lib/vmm/intel/vmx_msr.c:244-282`), so they
  are unknown MSRs. [C]
- **Side finding, needs a test:** VMCALL exits from any privilege level, and CR4.VMXE is always really set (`vmx.c:539`). So an ordinary guest
  process that runs `vmcall` may end the whole VM, unless HV itself injects a fault first. Injecting #UD for these exits (as `vmx.c:1097` does for
  XSETBV) is a few lines and worth doing whatever we decide here. [C + E]

### Would `kern.hv_support` be 1 in the guest?
- Not today. XNU sets it at boot from `vmx_hv_support()` ([S] https://git.saurik.com/apple/xnu.git/blob/refs/heads/master:/osfmk/kern/hv_support_kext.c).
  That needs VMX, the "true" controls, secondary controls, EPT and unrestricted guest
  ([S] https://opensource.apple.com/source/xnu/xnu-3248.30.4/osfmk/i386/vmx/vmx_cpu.c.auto.html; an old release, 15.8.3 not checked).
- So faked CPUID and MSRs would turn it to 1, but the first real VMXON would then end the VM. The flag alone is worth nothing. [E]
- `AppleHV.kext`, the kernel half of HV, is in Intel recovery ([C] branch `vmm-logs/51430721232-xcode`, `001.log:577`). I didn't check that our
  trimmed kernel collection keeps it, or that recovery has the HV and VZ libraries. VZ also starts a helper service, so it likely needs `launchd`. [E]

### Does HV allow it?
Yes, as building blocks. HV has no switch for nested VMX, but since macOS 10.15 it has what a VMM needs to emulate it:
- Shadow VMCS calls: `hv_vmx_vcpu_set_shadow_access`, `..._write_shadow_vmcs`
  ([S] https://developer.apple.com/documentation/hypervisor/hv_vmx_vcpu_set_shadow_access(_:_:_:).md).
- The control bit `CPU_BASED2_VMCS_SHADOW` ([S] https://developer.apple.com/documentation/hypervisor/1469645-vmx-capabilities.md). GitHub's Intel
  Macs offer it: "proc2 ... may be 1 0x00515cee" has bit 14 set ([C] `088.log` on `vmm-logs/51649490277-kboot`).
- More than one guest address space: `hv_vm_space_create`, `hv_vcpu_set_space`, `hv_vm_map_space`, for the inner guest's combined page tables
  ([S] https://developer.apple.com/documentation/hypervisor/hv_vm_space_create(_:).md).

### How other products do it
| Product | How |
| --- | --- |
| VMware Fusion 12+ on macOS 11+ | On HV. A user reported nested virtualization missing at first, because Fusion now has to use Apple's framework ([S] https://community.broadcom.com/vmware-cloud-foundation/communities/community-home/digestviewer/viewthread?GroupId=7165&MessageKey=e8a25c08-c307-4ced-a265-d8499a00a350&CommunityKey=0c3a2021-5113-4ad1-af9e-018f5da40bc0). The 12.1 notes: "now supported on the CPU models without the VMCS shadowing feature" ([S] https://docs.vmware.com/en/VMware-Fusion/12.1.0/rn/VMware-Fusion-1210-Release-Notes.html), so with shadowing it worked already. In that thread one user calls it unusably slow, another says it works |
| Parallels, Intel | Only with Parallels' own hypervisor (kernel extension), not with Apple's; not for macOS guests ([S] https://kb.parallels.com/en/116239) |
| QEMU with HV, Intel | Its CPUID filter drops VMX ([S] https://qemu.googlesource.com/qemu/+/refs/tags/v4.1.0-rc1/target/i386/hvf/x86_cpuid.c; old version read) |

So Fusion shows it can be done without a kernel extension, and that speed is the problem.

### What we would have to write [E]
1. CPUID bit, MSRs 0x3A and 0x480-0x491, CR4.VMXE rules.
2. VMXON, VMXOFF, VMCLEAR, VMPTRLD, VMPTRST, VMREAD, VMWRITE, INVEPT, INVVPID, with all their error codes.
3. VMLAUNCH/VMRESUME: check the inner VMCS, merge it with ours (controls, MSR and I/O bitmaps, TSC offset), swap state both ways.
4. Decide for each exit whether it goes to the inner VMM or to us; the same for interrupts and injected events.
5. Combined page tables in a second address space, filled on faults and dropped on INVEPT. Each entry is a system call for us.
6. Tests: our Linux/KVM setup can carry most of this, so it wouldn't need Macs at first.

Size: thousands of lines, months to make reliable. Each inner exit costs several outer ones. On GitHub's Intel Macs it would be a third level. The market
shrinks too: Podman 6 no longer publishes an Intel Mac installer, and Podman 5 is supported until June 2027 ([S] https://podman-desktop.io/blog/intel-mac-podman-6-transition).

## 2. Apple silicon host
- Nested virtualization exists since macOS 15 in HV through EL2, a higher processor level offered to the guest: `hv_vm_config_set_el2_enabled` ([S] https://developer.apple.com/documentation/updates/hypervisor.md).
  A developer booted Linux at EL2 with it on an M3 Pro ([S] https://developer.apple.com/forums/thread/775546).
- VZ has the switch only on `VZGenericPlatformConfiguration`; macOS guests need `VZMacPlatformConfiguration`. Apple's engineer, May 2026: "nested virtualisation is
  not supported with macOS guests", intentional, and support "would require new API" ([S] https://developer.apple.com/forums/thread/827663).
- Also from Apple, on Docker in a macOS VM: "Neither Virtualization framework, nor Hypervisor framework can work from within the virtual machine"
  ([S] https://developer.apple.com/forums/thread/749809).
- macOS 26 and 27: the "Hypervisor updates" page (stored copy of November 2026) lists nothing on this after June 2024. The WWDC26 session on VZ doesn't mention it ([S] https://developer.apple.com/videos/play/wwdc2026/224/).
  I found nothing saying that it changed in 27.
- **The M5 Max doesn't change this.** The chip should support nesting for Linux guests (M3 and later). `isNestedVirtualizationSupported` on the Mac is the only sure check ([S] https://developer.apple.com/forums/thread/860473).
- **Our own loader doesn't get around it either [E].** We could switch EL2 on, but Apple's kernel for VMs is entered at EL1 ([C] `docs/apple-silicon/kernel-entry.md:32` on the
  Apple silicon branch, itself an inference there). On GitHub's arm64 runners, which are macOS VMs, `kern.hv_support` doesn't even exist
  ([S] https://github.com/actions/runner-images/issues/9460). The part that would use EL2 seems to be absent, and it is closed source.

**An untested idea for both hosts [E]:** put our own `Hypervisor.framework` stand-in into the guest that passes `hv_*` calls to the host, which runs the inner VM beside ours on
the same memory. No nested hardware needed. It could serve QEMU, libkrun and the Android emulator, which call HV directly, but not VZ users (Docker Desktop, Apple `container`).
A research project, not a plan.

## 3. GitHub's hosted runners
| | macos-15-intel | arm64 images |
| --- | --- | --- |
| VM inside the runner | Works: it's how our VMM is tested | No. "Nested-virtualization is not supported due to the limitation of Apple's Virtualization Framework" ([S] https://docs.github.com/en/actions/reference/runners/github-hosted-runners) |
| Docker | Not in the image's software list as far as I could see ([S] https://github.com/actions/runner-images/blob/releases/macos-15/20260715/images/macos/macos-15-Readme.md); an action sets it up with Colima ([S] https://github.com/douglascamata/setup-docker-macos-action) | Same action: unsupported. QEMU with `hvf` fails with `HV_UNSUPPORTED` (issue 9460) |
| Android emulator | Installed (36.6.11, same list), with acceleration [E] | No acceleration |

- For emulator jobs the common action recommends Ubuntu with KVM, "2-3 times faster" than macOS ([S] https://github.com/ReactiveCircus/android-emulator-runner).
- So our guest on Apple silicon is no worse than GitHub's own arm64 Macs: workflows written for those already avoid Docker. [E]

## 4. Alternatives without a VM in the guest

### (a) Client in the guest, engine in a sibling Linux VM (recommended)
- **Linux VM on both hosts:** VZ runs Linux guests on Intel and Apple silicon Macs ([S] https://developer.apple.com/documentation/virtualization.md). Our VMM still has hyperkit's Linux
  loader (`-f kexec`, `hyperkit.c:810`) and boots Linux on KVM (`vmm/kvm/README.md`, "Linux guest"); Linux under it on a Mac isn't tested in what I read. [C] Start with VZ. [E]
- **Clients:** Docker's Mac archive "includes the Docker client only", without `buildx` and `compose` ([S] https://docs.docker.com/engine/install/binaries.md); 29.10.2 is there for both processors
  (https://download.docker.com/mac/static/stable/). Podman takes `CONTAINER_HOST` with ssh, tcp or unix addresses ([S] https://docs.podman.io/en/latest/markdown/podman-remote.1.html).
- **Path:** neither client speaks vsock, so our agent listens on `/var/run/docker.sock` in the guest and relays to host port N, and `uvm` relays that to the Linux VM. Our vsock device already offers a guest's
  connections as host sockets, `PATH/00000002.PPPPPPPP` (`lib/pci_virtio_sock.c:49-54`). [C] No network card, no open port, no root. A few hundred lines. [E]
- **What will surprise people [E]:**
  - `-v $PWD:/src` names a path in the Linux VM, not in the guest. It needs a folder shared by both VMs. Without one, only `docker cp`, `docker build` (sends its files) and volumes work.
  - `-p 8080:80` opens on the Linux VM; `localhost:8080` in the guest needs another relay (watch Docker's events, open the same port in the guest).
  - Testcontainers needs both: the socket and its host override.
  - Give each macOS VM its own Linux VM: access to a Docker socket is root in that VM.
- **Apple `container` as the engine:** Apple silicon and macOS 26 only ([S] https://github.com/apple/container). Socktainer gives it "partial compatibility with the Docker REST API"
  ([S] https://socktainer.github.io/docs/intro). A plain `dockerd` is simpler and also covers Intel. [E]

### (b) QEMU without acceleration (TCG) in the guest
- Speed: Android booted 8-9 times slower than with KVM for x86_64 and 12 times for aarch64, 42 times with the default pointer-authentication setting
  ([S] https://linaro.atlassian.net/wiki/spaces/QEMU/pages/29465968650/Android+QEMU+boot+time+analysis). In our own TCG setup compiling is about 20 times slower, and a small Linux runs its first command after about 4 s
  ([C] `vmm/kvm/README.md:52-55`). Fine for a smoke test, not for builds. [E]
- Signing: `com.apple.security.cs.allow-jit` is needed only if the program uses the hardened runtime; without it `MAP_JIT` works with no entitlement
  ([S] https://developer.apple.com/documentation/apple-silicon/porting-just-in-time-compilers-to-apple-silicon.md). On Apple silicon the program must still be signed, ad hoc is enough, unless the guest's checks are off. [E]
- Good as a fallback layer: it needs nothing from the host.

### (c) Android devices
| Way | Verdict |
| --- | --- |
| Emulator on the host, `adb` in the guest | Best. Full speed. `adb` works over TCP; Microsoft documents this for a Windows VM on a Mac with port forwarding or ssh ([S] https://learn.microsoft.com/en-us/dotnet/maui/android/emulator/mac-with-windows-vm?view=net-maui-9.0). The emulator listens on the host's `localhost` only, so forward 5555 through vsock like (a) |
| redroid in the sibling Linux VM | Good for headless tests. Android as a container; its docs list kernel options (binderfs), not KVM; arm64 and amd64 ([S] https://docsearch.algolia.com/mcp/docs/repo/remote-android/redroid-doc). Use the `_64only` images on Apple silicon ([S] tags: https://hub.docker.com/r/redroid/redroid), whose chips have no 32-bit mode [E]. Check that our Linux kernel has binderfs. Needs `--privileged` |
| Cuttlefish in the sibling VM | Needs `/dev/kvm` ([S] https://source.android.com/docs/devices/cuttlefish/get-started). Possible on M3 and later, where Linux guests can nest; not on an Intel host |
| Emulator in the guest, `-accel off` | Intel guest with an x86_64 image: 5 to 10 minutes to boot and laggy [E, from Linaro's 260-280 s on a strong machine]. Apple silicon guest with an arm64 image: slower still, and I found no proof that the Mac build runs without HV |
| ATD images | Smaller system for tests, no hardware rendering. The page says "ATDs currently support only API level 30" ([S] https://developer.android.com/studio/test/managed-devices?hl=en). They cut load, not the cost of emulating the processor. Add `-gpu swiftshader_indirect` |

Google says plainly: "You can't run a VM-accelerated emulator inside another VM" ([S] https://developer.android.com/studio/run/emulator-acceleration).
API 37 images need 4 GB of memory for the device alone ([S] https://developer.android.com/studio/releases/emulator).

## 5. Android command-line tools without any VM

| Tool | Needs | In the guest |
| --- | --- | --- |
| `sdkmanager`, `avdmanager`, `lint`, `apkanalyzer`, `retrace` | Java; network for `sdkmanager`. Separate Mac archives for Intel and ARM ([S] https://developer.android.com/studio.md) | Should work [E] |
| Gradle builds | JDK 17 for Android Gradle plugin 8 ([S] https://developer.android.com/build/jdks), an SDK platform, build tools. `aapt2`, a native program, compiles the resources ([S] https://developer.android.com/tools.md) | Should work [E]. Give it 4 GB or more and a writable `~/.gradle` and `~/.android` |
| Local unit tests, Robolectric | Java only; Robolectric downloads Android jars | Should work [E] |
| `apksigner`, `d8`/R8 | Java | Should work [E] |
| `adb` | Native program; a server on local port 5037. `adb connect HOST:5555` for remote devices ([S] https://developer.android.com/tools/adb) | TCP should work; USB devices don't reach the guest [E] |
| NDK, CMake | Native compilers | Should work [E] |
| `emulator`, `connectedAndroidTest` | A device | Section 4 (c) |

Not checked: which system libraries `aapt2` and `adb` load, and whether recovery has them. Google's download server is blocked from this machine. Java is the main risk: it is large, uses a JIT and loads
many frameworks for windows, so use a headless build and test `java -version`, then `sdkmanager --list`. [E]

## Next steps, cheapest first [E]
1. Inject #UD for VMX instructions in our VMM, after a one-line `vmcall` test in the guest.
2. Layer test: Docker client, headless JDK 17, `sdkmanager`, `aapt2 version`, `adb version` in the guest.
3. Prototype: Linux VM through VZ with `dockerd`, socket relayed over vsock, `docker run hello-world` from the guest. GitHub's Intel Macs may be able to test it; Apple silicon needs the M5 Max.
4. Then a folder shared by both VMs, and port relays.
