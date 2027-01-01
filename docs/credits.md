# What helped us

Open source and research that macos-uvm is built on or learned from. Thank you to everyone in these lists.

Licences are the ones that each project's repository stated on 25 December 2026, or on the day it was added. "None stated" means that we found no licence there, so nothing may be copied from it. "Not checked" means
exactly that. From GPL and other copyleft projects we take facts, never code, unless the list says that we run the program itself.

## In the installer

Their licence texts are installed in `/usr/local/share/macos-uvm/licenses`; [NOTICE.md](../packaging/licenses/NOTICE.md) says which file belongs to which part.

| Source | By | Licence | What it does for us |
|---|---|---|---|
| [HyperKit](https://github.com/moby/hyperkit) | Docker | BSD-2-Clause, single files BSD-3-Clause and others | **Code adapted.** Our own monitor, `uvm-vmm-core`, started from it |
| [xhyve](https://github.com/machyve/xhyve) | the xhyve developers | BSD-2-Clause | **Code adapted**, through HyperKit: bhyve on Apple's Hypervisor framework. Its timers go back to [OSv](https://github.com/cloudius-systems/osv) and FreeBSD |
| [bhyve](https://github.com/freebsd/freebsd-src) | FreeBSD, NetApp and many others | BSD-2-Clause | **Code adapted**, through xhyve: disks, virtio, clocks, interrupts, the instruction emulator; the console device came from it later |
| [vmnet code of MirageOS](https://mirage.io) | the MirageOS project, Anil Madhavapeddy | ISC-style, in the file's header | **Code adapted**, through HyperKit: the network card |
| [EDK II](https://github.com/tianocore/edk2) | TianoCore, Rebecca Cran for bhyve's part | BSD-2-Clause-Patent | **Built in:** the firmware for starts that don't load the kernel directly; our own `UvmPkg` uses its libraries |
| [OpenCore](https://github.com/acidanthera/OpenCorePkg) | acidanthera | BSD-3-Clause | **Built in:** starts macOS from that firmware. We also read the format of Apple's chunklists in its `macrecovery.py`. Its sample tables show the property `plugin-type` that `UVM_VMM_ACPI_PLUGIN` gives |
| [Lilu](https://github.com/acidanthera/Lilu) and [VirtualSMC](https://github.com/acidanthera/VirtualSMC) | vit9696, acidanthera | BSD-3-Clause; Lilu holds HDE64 by Vyacheslav Patkov (BSD-2-Clause) and Apple's [LZVN decoder](https://github.com/lzfse/lzfse) (BSD-3-Clause) | **Built in**, for the same starts |
| [OSX-KVM](https://github.com/kholia/OSX-KVM) | Dhiru Kholia | none stated | **Built in:** our OpenCore configuration is made from its version of OpenCore's sample. To be replaced by OpenCore's own sample, because of the missing licence |
| [swift-argument-parser](https://github.com/apple/swift-argument-parser), [swift-crypto](https://github.com/apple/swift-crypto), [swift-asn1](https://github.com/apple/swift-asn1) | Apple | Apache-2.0 | **Built in:** `uvm`'s command line and checksums |
| [Yams](https://github.com/jpsim/Yams) with [libyaml](https://github.com/yaml/libyaml) | JP Simard; Kirill Simonov, Ingy döt Net | MIT | **Built in:** reads the manifest |
| [Go](https://github.com/golang/go) | the Go authors | BSD-3-Clause | **Built in:** the runtime and standard library of `uvm-runner` |
| [gvisor-tap-vsock](https://github.com/containers/gvisor-tap-vsock) | the containers project | Apache-2.0 | **Built in**: the VM's network without special rights on the Mac. On Apple silicon, and on Intel from 0.0.10, built from its source with uvm's filter (vmm/net/README.md) |

## Code in our repository that isn't in the installer

| Source | By | Licence | What it does for us |
|---|---|---|---|
| [XNU](https://github.com/apple-oss-distributions/xnu), with `bootstrap_cmds`, `AvailabilityVersions` and `libdispatch` | Apple | APSL-2.0; libdispatch Apache-2.0 | **Code adapted** in `vmm/kernel`, for kernels of our own that we use to learn and test. Reading it told us what to change in Apple's shipped kernel while it loads. Its corecrypto headers have a licence that doesn't allow passing them on, so we wrote our own |
| [PureDarwin](https://github.com/PureDarwin/PureDarwin) and its [iig-tools](https://github.com/PureDarwin/iig-tools) | the PureDarwin project | BSD-3-Clause, Apple's parts APSL-2.0 | **Used** in our test kernel's build: its DriverKit message code. We also read how it brings up launchd |
| [Hybrid Hypervisor](https://github.com/nfzerox/virtualintelmaconapplesilicon) | nfzerox, Sam Henri Gold | MIT | **Used** for Intel guests on Apple silicon, in uvm Preview from 0.0.14 on: translates their code. Downloaded at one commit when it's built; we keep four patches, under its own licence, and our own part for keeping translations. Its licence text lies beside the program in the app |
| [cloudflared](https://github.com/cloudflare/cloudflared), [golang.org/x/crypto](https://pkg.go.dev/golang.org/x/crypto/ssh) | Cloudflare; the Go authors | Apache-2.0; BSD-3-Clause | **Used** by the test app for Apple silicon: the way into a session that its user opens. cloudflared is downloaded only then |
| [macrdp](https://github.com/0rg4n1z4t10n/macrdp) | this project's owner | Apache-2.0 | **Code adapted:** the events of a trackpad's swipe |

## Tools that our builds and tests run

None of these is copied into our repository or shipped.

| Source | By | Licence | What it does for us |
|---|---|---|---|
| [QEMU](https://github.com/qemu/qemu) with SeaBIOS and iPXE | the QEMU project | GPL-2.0 | Tests on Linux and on GitHub's Macs, macOS as a comparison, Apple silicon's loader under emulation. Its `vmapple` machine and the patches on its list were read too |
| [Linux](https://github.com/torvalds/linux) and KVM | the Linux developers | GPL-2.0; the headers with the syscall note | Runs our monitor on GitHub's Linux machines. We wrote our shared folders from the FUSE protocol in its headers, and our KVM part from its documentation |
| [BusyBox](https://busybox.net) and [Alpine Linux](https://alpinelinux.org) | their projects | BusyBox GPL-2.0, Alpine's packages each their own | Small Linux guests for tests |
| [Kernel Debug Kits](https://github.com/dortania/KdkSupportPkg), copies | Apple, copied by Dortania | Apple's own, no redistribution | Names of kernel functions, read on a Mac after checking Apple's signature. Nothing of it is kept |
| [cctools and ld64](https://github.com/conda-forge/cctools-and-ld64-feedstock) | Apple, built by conda-forge | APSL-2.0; the recipe BSD-3-Clause | Links our test kernel on Linux |
| LLVM and clang, GCC, [NASM](https://github.com/netwide-assembler/nasm), [ACPICA](https://github.com/acpica/acpica) | their projects | not checked one by one | Compile the firmware, the kernel and the tests; ACPICA's also check our ACPI tables |
| [Zig](https://ziglang.org) | the Zig Software Foundation | MIT | Compiles programs for macOS on Linux |
| [Unicorn](https://github.com/unicorn-engine/unicorn) | the Unicorn project | GPL-2.0 (not read at its source) | Runs m1n1's first steps on Linux before a Mac is asked for |
| [Swift](https://github.com/swiftlang/swift) and its [Docker images](https://github.com/swiftlang/swift-docker) | Apple and the Swift project | Apache-2.0 | Builds the engine for Intel guests on Linux |
| [purego](https://github.com/ebitengine/purego), [golang.org/x/arch](https://pkg.go.dev/golang.org/x/arch/arm64/arm64asm) | Ebitengine; the Go authors | Apache-2.0; BSD-3-Clause | Small tools of ours that look at a guest's programs |
| [mtools](https://www.gnu.org/software/mtools/) | David Niemi, Alain Knaff and others | GPL-3.0 | Fills `opencore.img` when the PKG is built on Linux; only run, not in the PKG |
| [bomutils](https://github.com/hogliux/bomutils) | Fabian Renn-Giles | GPL-2.0 | Its `lsbom` read the file list of our PKG writer in a test; its source was read for the names of the fields, nothing is copied |
| [Swift's toolchain for macOS](https://www.swift.org), [swift-foundation](https://github.com/swiftlang/swift-foundation) and [swift-collections](https://github.com/apple/swift-collections) | Apple and the Swift project | Apache-2.0 with the runtime exception | A trial that compiles uvm's Swift for macOS on Linux; not in the PKG yet |
| [Capstone](https://github.com/capstone-engine/capstone) | Nguyen Anh Quynh | BSD-3-Clause | Disassembles kernels while we look for what to change |
| [dmg2img](https://github.com/Lekensteyn/dmg2img), [The Sleuth Kit](https://github.com/sleuthkit/sleuthkit), [lzfse](https://github.com/lzfse/lzfse), 7-Zip, hfsprogs | their projects | GPL-2.0; several; BSD-3-Clause; not checked; not checked | Read Apple's disk images on Linux while we compare macOS versions; the images are deleted at once |
| [ShellCheck](https://github.com/koalaman/shellcheck), [actionlint](https://github.com/rhysd/actionlint) | Vidar Holen; rhysd | GPL-3.0; MIT | Check our scripts and workflows |
| [GitHub's actions](https://github.com/actions) (`checkout`, `cache`, `setup-go` and others), [runner](https://github.com/actions/runner), [runner-images](https://github.com/actions/runner-images) | GitHub | MIT | Run our workflows. `uvm-runner` starts the runner in a VM; its launchd template and the images' scripts showed us what a macOS runner needs |

## Projects we read

Facts and ideas only, no code.

| Source | By | Licence | What it helped with |
|---|---|---|---|
| [Ambrosia](https://github.com/steelbrain/ambrosia) | steelbrain | GPL-2.0-or-later or LGPL-3.0-or-later | Proof that Apple's kernel starts on Apple silicon without Apple's firmware; what the device tree must say |
| [reims-vgpu](https://github.com/steelbrain/reims-vgpu), [metal2vulkan](https://github.com/steelbrain/metal2vulkan) | steelbrain | GPL-2.0-or-later or LGPL-3.0-or-later; GPL-2.0 and GPL-3.0 texts | How macOS talks to a virtual graphics card |
| [metal-virtio](https://github.com/defilantech/metal-virtio) | defilantech | Apache-2.0 | Metal over a virtio device |
| [qemu-macos](https://github.com/qemus/qemu-macos) | qemus | MIT; QEMU itself GPL-2.0 | How a QEMU build for macOS guests brings up a graphics card. Read only |
| [m1n1](https://github.com/AsahiLinux/m1n1), [asahi-nvram](https://github.com/AsahiLinux/asahi-nvram), [Asahi Linux's documentation](https://asahilinux.org/docs/) | Asahi Linux | m1n1 MIT up to 1.9.9, GPL-2.0-or-later from 2.0.0 (read in its sources on 29 December); asahi-nvram MIT | Handing over to the kernel, watching macOS from below, the settings store; the A12Z's interrupt controller, PCI port and pins; that the Mac's SMC gives keys it doesn't describe. Both versions were also run, built unchanged, between our VM and Apple's kernel, in tests only |
| [xnulinux](https://github.com/AFK-surf/xnulinux) | AFK-surf | GPL-2.0-only and others, by folder | Starting Apple's programs without launchd; how fast macOS can come up |
| [vphone-cli](https://github.com/Lakr233/vphone-cli) and its research pages | Lakr233 | MIT | That a monitor of one's own on the public Hypervisor framework is enough |
| [kido](https://github.com/kido-sh/kido) and [KidoDarwin](https://github.com/kido-sh/darwin) | kido-sh | Apache-2.0; KidoDarwin by part: APSL-2.0, BSD, Apache-2.0, MPL-2.0 | A Darwin guest that starts in about a second |
| [Tart](https://github.com/openai/tart), [macos-image-templates](https://github.com/cirruslabs/macos-image-templates) | Cirrus Labs, now OpenAI | FSL-1.1, later Apache-2.0; MIT | macOS images in a container registry, saved states, runner images |
| [geranos](https://github.com/macvmio/geranos) | macvmio | Apache-2.0 | Moving large sparse disks through a registry |
| [Lume and cua](https://github.com/trycua/cua) | trycua | MIT | Comparison, SIP inside VMs, how the window server keeps windows |
| [vz-macos and its Apple bindings](https://github.com/tmc/vz-macos), [cove](https://github.com/tmc/cove) and [apple](https://github.com/tmc/apple) | tmc | MIT; the other two not checked | What the Virtualization framework can do, public and private |
| [vz](https://github.com/Code-Hex/vz) | Code-Hex | MIT | Names of calls in the Virtualization framework |
| [UTM](https://github.com/utmapp/UTM) | the UTM project | Apache-2.0 | Limits of macOS guests |
| [Lima](https://github.com/lima-vm/lima) | the Lima project | Apache-2.0 | That GitHub's Intel Macs get lost with two VMs at once, seen without our code |
| [rund](https://github.com/darwin-containers/rund) | darwin-containers | Apache-2.0 | Why containers for macOS itself don't work, and what programs miss there |
| [container](https://github.com/apple/container) | Apple | Apache-2.0 | Direct kernel starts for Linux guests |
| [scaleset](https://github.com/actions/scaleset) | GitHub | MIT | Short-lived runners |
| [jbinit](https://github.com/palera1n/jbinit), [Dopamine](https://github.com/opa334/Dopamine), [qemu-t8030](https://github.com/TrungNguyen1909/qemu-t8030) | palera1n; opa334; Trung Nguyen | MIT and LGPL-3.0; MIT; GPL-2.0 as a whole, parts LGPL-2.1, as QEMU | A first process of one's own that hands over to launchd; qemu-t8030 also for what an Apple chip's kernel asks of its machine. Read, not copied |
| [darwin-xnu-build](https://github.com/blacktop/darwin-xnu-build) and a [device tree](https://gist.github.com/blacktop/c480ec1eeb87767e714e054f78128c42) | blacktop | MIT; none stated | Building XNU, and a device tree to compare with |
| [Virtual-iBoot-Fun](https://github.com/NyanSatan/Virtual-iBoot-Fun), [vma2pwn](https://github.com/nick-botticelli/vma2pwn), [vz-kext-loader](https://github.com/openzfsonosx/vz-kext-loader), [VirtualizationDemo](https://github.com/zhuowei/VirtualizationDemo), [super-tart-vphone-writeup](https://github.com/wh1te4ever/super-tart-vphone-writeup) | NyanSatan; nick-botticelli; OpenZFS on OS X; Zhuowei Zhang; wh1te4ever | none stated; LGPL-3.0; none stated; not checked; not checked | What starts before the kernel in Apple's own virtual Macs |
| [Inferno](https://github.com/ifquant/Inferno), a fork of ChefKiss Inferno, itself made from QEMU | ChefKiss; ifquant | GPL-3.0, its own code AGPL-3.0 | What an older Apple chip's kernel asks of its machine, for macOS 11 on the A12Z's kernel. Read, not copied |
| [appledb](https://github.com/littlebyteorg/appledb), [macOSdb](https://github.com/starhaven-io/macOSdb), [ipsw.me](https://ipsw.me) | their authors | not checked | Which builds of macOS exist and where Apple keeps them |
| [OpenCore Legacy Patcher](https://github.com/dortania/OpenCore-Legacy-Patcher), [the macOS 12 SDK's headers](https://github.com/hexops-graveyard/sdk-macos-12.0) | Dortania; kept by hexops | not checked; Apple's own | Names of drivers and calls while we looked for macOS 11's kernel for VMs |
| [pymobiledevice3](https://github.com/doronz88/pymobiledevice3), [idevice](https://github.com/jkcoxson/idevice) | doronz88; jkcoxson | GPL-3.0; MIT | Which fields a request to Apple's signing service holds. Facts only, our request is written from them and from Apple's own manifest |
| [libdispatch](https://github.com/apple-oss-distributions/libdispatch), [Libc](https://github.com/apple-oss-distributions/Libc) | Apple | Apache-2.0; APSL-2.0 | The queue that lost its workers in macOS 11 and 12; how programs learn that they run in recovery |
| [dyld](https://github.com/apple-oss-distributions/dyld) 750.6, [kext_tools](https://github.com/apple-oss-distributions/kext_tools) 692.100.6, [IOKitUser](https://github.com/apple-oss-distributions/IOKitUser) 1726.140.1, [launchd](https://github.com/apple-oss-distributions/launchd) 842, [DiskArbitration](https://github.com/apple-oss-distributions/DiskArbitration) 342.80.2, [diskdev_cmds](https://github.com/apple-oss-distributions/diskdev_cmds) 667.40.1, [hfs](https://github.com/apple-oss-distributions/hfs) 522.100.5 | Apple | APSL-2.0 | Read only: how the loader spaces libraries (733.8); when a program takes its libraries out of the shared cache and which ones the cache tool leaves out; the two forms of a program's list of pointers; how `kextcache` links drivers into a kernel file; what 10.9 waits for before its single-user shell; which disks a desktop asks about; how 10.15 starts from HFS+; by what 10.12's cache tool knows a library (dyld 433.5); how a program learns that it runs in a recovery (Libc's `os_variant`) |
| [WebKit](https://github.com/WebKit/WebKit) | the WebKit project | BSD, LGPL-2.1 | Where Metal keeps compiled programs, and what a browser's graphics process needs |
| [Aurora Silicon's Linux](https://github.com/aurora-silicon/linux/pull/898) and [its blog](https://aurorasilicon.org/blog/hello-neo/), [a list of the M5's processor features](https://gist.github.com/arianvp/23bfd2a360116ac80c39f553cae56b3a) | aurora-silicon; arianvp | GPL-2.0; none stated | What Apple's processors offer a translator of Intel code |
| [l4h](https://github.com/losfair/l4h), [UniXNU](https://github.com/UniXNU/UniXNU) | losfair; UniXNU | GPL-2.0; BSD-2-Clause-Patent | What the kernel expects on other hardware |
| [mac-os-debloat](https://github.com/binary-person/mac-os-debloat) | binary-person | not checked | Which services macOS can do without |
| [yabai](https://github.com/asmvik/yabai), [iShareScreen](https://github.com/renegadelink/iShareScreen), [macOS-API](https://github.com/BarutSRB/macOS-API) | asmvik; renegadelink; BarutSRB | MIT; AGPL-3.0; none stated | Showing single windows |
| [osmates](https://github.com/osmates/osmates), [macOS-vz-kubelet](https://github.com/DynacomSolutions/macOS-vz-kubelet), [ctrs](https://github.com/joshuarli/ctrs), [nixidae](https://github.com/nixidae/nixidae) | their authors | MIT; not checked; Apache-2.0; Apache-2.0 | Measured start times, and traps with vsock |
| [Virtual Intel Mac](https://github.com/nfzerox/VirtualIntelMacOnAppleSilicon) with Hybrid Hypervisor, [lima-hybrid-hypervisor](https://github.com/lima-vm/lima-hybrid-hypervisor) | nfzerox and Sam Henri Gold; the Lima project | MIT for the engine, QEMU's GPL-2.0 for the rest; Apache-2.0, its QEMU patches GPL-2.0-or-later | How a translator that runs inside a VM starts Intel systems on Apple silicon |
| [Rootstock](https://github.com/steelbrain/rootstock) | steelbrain | GPL-2.0-or-later or LGPL-3.0-or-later; its tables from Arm's documents BSD-3-Clause | The reverse of our Intel engine, ARM systems on x86 processors, with its failures and their figures written down: what an engine of this kind has left to win, and what not to try. Read, nothing taken |
| [Project Malum](https://github.com/Cam396/ProjectMalum), [pectin](https://github.com/Cosmo/pectin) | Cam396; Cosmo | MIT by our reading of its files, third parties' parts by their own; MIT, the same | macOS 27 on a Raspberry Pi 5. Malum's four small test programs, built from its source and run, not copied, showed what Rosetta got wrong in our VM |
| [EL1EVEN](https://github.com/surfine/el1even) | surfine | its kernel patches APSL-2.0, its QEMU patch GPL (as we noted it on 29 December, not read a second time) | macOS 11 in a VM on Apple silicon: which waits its start holds. Read, nothing taken |
| [Rosettus for Mojave](https://github.com/pf67j9nwfh-web/Rosettus) | Rosettus contributors | MIT (as we noted it on 29 December, not read a second time) | Read, not used: PowerPC programs on 10.14 with the Rosetta of 10.6. Names Apple's own addresses for the 10.6.8 updates, and that without a library cache each start links and translates far more, as we saw |
| [AutoDMG](https://github.com/MagerValp/AutoDMG) | Per Olofsson | Apache-2.0 (as we noted it on 29 December, not read a second time) | **Read only:** that Apple's command `installer` fills an APFS disk from `OSInstall.mpkg`, and which two variables it wants (`intel-guests/tests/install.sh`) |
| [get.sh](https://mavericksforever.com/get.sh) | Wowfunhappy and others named there | none stated | **Read only:** what a recovery's request for its installer is made of. Our `intel-guests/ask/ask-apple.c` is written anew and sends only the numbers of the Mac it runs on. |
| [FEX](https://fex-emu.com/), [Box64](https://github.com/ptitSeb/box64) | the FEX developers; ptitSeb | MIT | That translators for programs don't carry a whole system |
| [Experiment with macOS for ARM on Intel PCs](https://github.com/steelbrain/experiment-macOS-arm64-on-linux-x86), [Anathema](https://github.com/miguelo96/anathema), [Hao](https://github.com/lythka/hao-patcher), [LosOS](https://github.com/losos-project/desktop/pull/272), [guide by Cylance](https://github.com/cylance/macos-arm64-emulation) | steelbrain; summythq and miguelo96; lythka; dasmatus; Cylance | none stated; MIT, one file GPL; MIT; not checked; none stated | How far macOS for ARM gets on Intel processors, and which ways mix macOS releases |
| [liberator](https://github.com/nullmoth/liberator), [daisy](https://github.com/nullmoth/daisy), [nvidia-macos-driver](https://github.com/nullmoth/nvidia-macos-driver) | nullmoth | liberator PolyForm Noncommercial; the others not checked | What newer macOS needs on Intel hardware |

## Articles, talks, documentation and forum threads

| Source | What it helped with |
|---|---|
| [The Eclectic Light Company](https://eclecticlight.co/), Howard Oakley | What happens during a start, cryptexes, launch constraints, limits of VMs on Apple silicon; a dozen articles |
| [khronokernel](https://khronokernel.com/macos/2023/08/18/AS-VM-SERIAL.html) | Kernel collections and the serial console in a virtual Mac |
| [theevilbit](https://theevilbit.github.io/): [boot tasks](https://theevilbit.github.io/beyond/beyond_0034/), [rc.trampoline](https://theevilbit.github.io/beyond/beyond_0035), [launch constraints](https://theevilbit.github.io/posts/launch_constraints_deep_dive), Csaba Fitzl | What launchd does first, and which programs it refuses |
| [The Apple Wiki](https://theapplewiki.com/wiki/OTA_Updates/Mac) | Where Apple still keeps old macOS versions; [launch constraints](https://theapplewiki.com/wiki/Dev:Launch_Constraints) |
| [Mr. Macintosh](https://mrmacintosh.com/how-to-download-macos-catalina-mojave-or-high-sierra-full-installers/), [Internet Archive](https://web.archive.org/) | Addresses of old installers |
| [Boot logs](https://gist.github.com/nick-botticelli/5398b9c3dd7dc2b9101f6037f585f72f) by nick-botticelli, notes by [zhuowei](https://gist.github.com/zhuowei/5aa668e76f387374cd56848313aa2197), [steven-michaud](https://gist.github.com/steven-michaud/fda019a4ae2df3a9295409053a53a65c) and [steelbrain](https://gist.github.com/steelbrain/c50a281d8f10154ef7e38f4863fc89df); no licence stated in steven-michaud's | launchd's restore mode, the kernel's self tests, loading drivers, the device tree; [a second one by steven-michaud](https://gist.github.com/steven-michaud/16cff5628850799e428a2f2c56029677) on kernels for VMs |
| [UniXNU's documentation](https://unixnu.com/concepts/prelink), [PureDarwin's handbook](https://puredarwin.org/handbook/release-notes/2026.12.html) | How the kernel's drivers are linked and loaded |
| [Misadventures in DTrace](https://jade.fyi/blog/misadventures-in-dtrace/), jade | A development kernel in a VM |
| [Zhuowei Zhang: macOS 11.0.1 beta's kernel in QEMU](https://worthdoingbadly.com/xnuqemu3/), no licence stated; [qemu-t8030's wiki](https://github.com/TrungNguyen1909/qemu-t8030/wiki/Bringing-up-the-emulator) | That an arm64e kernel of macOS 11 starts outside a Mac, up to launchd, and what it asks for |
| [The Apple Wiki on "Dont Steal Mac OS X"](https://theapplewiki.com/wiki/Dont_Steal_Mac_OS_X.kext); the patches for QEMU's SMC by Vladislav Yaroshchuk and Pedro | Which programs Apple encrypted, and how others deal with it |
| The Apple Wiki on [VirtualMac2,1](https://theapplewiki.com/wiki/VirtualMac2,1) and [Apple's research VMs](https://theapplewiki.com/wiki/Pccvre) | The names of Apple's virtual machines |
| [Tart's issue 1261](https://github.com/openai/tart/issues/1261), [Motionbug](https://motionbug.com/virtualising-macos-27/), [Apple's forum](https://developer.apple.com/forums/thread/830118) | What macOS 27 as a guest needs on a Mac with macOS 26 |
| [threedots.ovh on Rosetta for Linux](https://threedots.ovh/blog/2022/06/quick-look-at-rosetta-on-linux/), [khronokernel on Ventura's libraries](https://khronokernel.com/macos/2022/06/22/VENTURA-DYLD.html) | How Rosetta is started, and which processors macOS's libraries are for |
| VESA's E-EDID standard, QEMU's description of its [standard VGA](https://www.qemu.org/docs/master/specs/standard-vga.html) | The plain screen for macOS 11 |
| [ComputingForGeeks](https://computingforgeeks.com/xnulinux-run-macos-27-on-linux-on-apple-silicon-tested/), [KextCache](https://kextcache.com/xnulinux/), [braindetox](https://braindetox.kr/posts/xnu_linux_kernel_module_macos_arm64.html), [Joshua Warren](https://joshuawarren.com/blog/macos-27-gpu-vm-t3-code-omarchy-apple-silicon/), [Lachlan Cox](https://lachlancox.dev/blog/2026-06-wwdc-virt-framework/) | Start times of other systems, and signing for the Virtualization framework |
| [QEMU's list on Patchew](https://patchew.org/QEMU/20260324204855.29759-1-mohamed@unpredictable.fr/20260324204855.29759-8-mohamed@unpredictable.fr), [Linaro on Android's start under QEMU](https://linaro.atlassian.net/wiki/spaces/QEMU/pages/29465968650/Android+QEMU+boot+time+analysis) | The virtual Mac's devices; the speed of emulation |
| Translating between processors: [Project Champollion](https://ffri.github.io/ProjectChampollion/part1/), Koh M. Nakagawa, FFRI; [why Rosetta 2 is fast](https://dougallj.wordpress.com/2022/11/09/why-is-rosetta-2-fast/), Dougall Johnson; [libkrun with Rosetta](https://tnk4on.github.io/libkrun-rosetta/), tnk4on; [Captive](https://www.usenix.org/conference/atc19/presentation/spink), Tom Spink, Harry Wagstaff and Björn Franke; [QEMU on Apple silicon](https://khronokernel.com/apple/silicon/2021/01/17/QEMU-AS.html), khronokernel; [Stela](https://kextcache.com/stela-apple-silicon-macos-x86-pc/) by Tyler Smith, told by KextCache; [macOS 27 on Intel](https://www.ujmix.com/macos-27-on-intel/), ujmix | Whether macOS of one processor can run on the other |
| How others run Macs: [CircleCI](https://support.circleci.com/en/articles/15091283), [MacStadium](https://docs.macstadium.com/orka/orka-resources/apple-silicon-based-support), [Namespace](https://namespace.so/blog/mac-at-any-scale), [Blacksmith](https://blacksmith.sh/blog/how-we-shipped-mac-runners-in-3-weeks), [WarpBuild](https://warpbuild.com/blog/macos-runners), [Bitrise](https://bitrise.io/blog/post/wwdc26-the-virtualization-framework-updates-that-matter-for-large-mac-fleets), [Earthly](https://earthly.dev/blog/macOS-native-containers) | What to expect of runners and their start times |
| Apple: [Hypervisor](https://developer.apple.com/documentation/hypervisor), [Virtualization](https://developer.apple.com/documentation/virtualization), [Platform Security](https://support.apple.com/guide/security/secc745a0845/web), [WWDC26 session 224](https://developer.apple.com/videos/play/wwdc2026/224/), and its manual pages as kept by [Keith Smiley](https://keith.github.io/xcode-man-pages/launchd.plist.5.html) | The interfaces we build on |
| Apple's developer forums: [nested VMs](https://developer.apple.com/forums/thread/827663), [the limit of two VMs](https://developer.apple.com/forums/thread/845455), [start times](https://developer.apple.com/forums/thread/830124), [save and restore](https://developer.apple.com/forums/thread/828750), [Tahoe's additions](https://developer.apple.com/forums/thread/787491), [signing over SSH](https://developer.apple.com/forums/thread/712005) and others | What the documentation leaves out |
| Apple's Technical Note TN1150 and its published [HFS+ source](https://github.com/apple-oss-distributions/hfs) (APSL-2.0) | How a volume and its journal are laid out: our tool writes them itself |
| [Docker's reference for `docker run`](https://docs.docker.com/reference/cli/docker/container/run/) | What the options with the same names do in `uvm` |
| [Virtio specification](https://docs.oasis-open.org/virtio/), OASIS; Intel's processor manuals; UEFI and ACPI specifications | The devices and the processor's virtualization |
| [GitHub's documentation](https://docs.github.com/en/rest/actions/self-hosted-runners) | Registering runners |

More links stand beside the facts in our other documents.

**Not used:** Apple's published source for its cloud system. Its licence allows a download only on an Apple computer and only to check that system. We fetched it once before reading that, deleted it, and use nothing of it.

## Tool layers

The recipes for developer tools download each tool from its maker; its licence comes with it. Anyone who builds a layer gets the tools from there, not from us. **Before a layer is published as an image, we
become the ones who pass the programs on**, and then this holds:

- **GPL programs need their source beside them.** The `basics` layer holds coreutils, make, rsync, patch, diffutils and gzip (GPL-3.0-or-later) and parts of xz and zstd that may be used under the GPL;
  the `git` layer holds Git (GPL-2.0), and `java` holds OpenJDK (GPL-2.0 with the Classpath exception). Publish the exact source archives and our build script next to the image, with their licence texts inside it.
  `layers/basics/sources.lock` already names the archives, and `build.sh` already puts the licence files into the layer.
- **Closed programs stay out of public images:** Google Chrome, Microsoft's build of Visual Studio Code, Android Studio and the Android SDK, and everything from Apple, such as the Command Line Tools and
  Xcode. Publish only the recipe that downloads or copies them.
- **All others** (Node.js, Python, uv, Go, Rust, CMake, Ninja, Ruby, Homebrew, CocoaPods, fastlane, Playwright, Docker's and Podman's clients, Zig, Firefox, Zed) are open source. Keep their licence files in the
  layer, and look at each one's terms once before it goes out: Zed and Firefox have copyleft parts, and Firefox's name is a trademark.

## Keeping this list

Which files of ours hold code of others, and under which licence: [licences.md](licences.md).

Whoever uses or reads something new adds a line here, or in their part's own list, which gets merged here: `vmm/CREDITS.md` for the monitor, `docs/apple-silicon/sources.md` for Apple silicon. A new part of the
installer also goes into `packaging/licenses/NOTICE.md`, with its licence text.
