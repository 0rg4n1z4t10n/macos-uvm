# What helped us on Apple silicon

Open source and research behind the start on Apple silicon and its windows. "Adapted" means that code of it is in our repository, with its notice.
"Used" means that we call or ship it unchanged. "Read" means facts only: no code was copied. "-" in the licence column: not checked, or a text.

| Source | Licence | What it helped with | How |
|---|---|---|---|
| [HyperKit](https://github.com/moby/hyperkit), [xhyve](https://github.com/machyve/xhyve) and bhyve | BSD-2-Clause | Disk, network and vsock devices | Adapted, `arm64-boot-test/pci/LICENSES.txt` |
| [macrdp](https://github.com/0rg4n1z4t10n/macrdp) | Apache-2.0 | The events of a trackpad's swipe | Adapted, `window/guest.m` |
| [gvisor-tap-vsock](https://github.com/containers/gvisor-tap-vsock) (`gvproxy`) | Apache-2.0 | The VM's network without rights on the Mac | Used |
| [cloudflared](https://github.com/cloudflare/cloudflared) | Apache-2.0 | The way into the test VM for a remote session | Used: the app downloads it when a session is set up |
| [golang.org/x/crypto](https://pkg.go.dev/golang.org/x/crypto/ssh) | BSD-3-Clause | The SSH server in the VM for a remote session | Used, `arm64-boot-test/guest/remote-licenses.txt` |
| [QEMU](https://www.qemu.org/docs/master/system/arm/vmapple.html), its `vmapple` machine and the patches discussed on its list | GPL-2.0-or-later | The virtual Mac's devices, the graphics card's two parts, the emulation of our rig | Read; the program is used in tests only |
| [XNU](https://github.com/apple-oss-distributions/xnu) | APSL-2.0 | Boot arguments, hand-over, key calls, root disk | Read |
| [Ambrosia](https://github.com/steelbrain/ambrosia) | GPL-2.0-or-later or LGPL-3.0-or-later | Proof that Apple's kernel starts without Apple's firmware; the device tree's gaps; key calls | Read |
| [reims-vgpu](https://github.com/steelbrain/reims-vgpu) | GPL-2.0-or-later or LGPL-3.0-or-later | Recovery's window server draws through Metal only, and ends 30 s after its start without a graphics card | Read |
| [m1n1](https://github.com/AsahiLinux/m1n1) and [Asahi Linux's documentation](https://asahilinux.org/docs/) | MIT, parts GPL-2.0-or-later | Hand-over to the kernel, tracing | Read |
| [asahi-nvram](https://github.com/AsahiLinux/asahi-nvram) | MIT | The settings store's header | Read |
| [vphone-cli](https://github.com/Lakr233/vphone-cli) | - | A monitor of one's own on the public Hypervisor framework is enough | Read |
| [xnulinux](https://github.com/AFK-surf/xnulinux) | - | Starting Apple's programs without launchd | Read |
| [blacktop's device tree and kernel notes](https://gist.github.com/blacktop/c480ec1eeb87767e714e054f78128c42), [darwin-xnu-build](https://github.com/blacktop/darwin-xnu-build) | - | A device tree to compare with | Read |
| [nick-botticelli's boot logs](https://gist.github.com/nick-botticelli/5398b9c3dd7dc2b9101f6037f585f72f) | - | launchd's restore mode and its times | Read |
| [vz-macos](https://pkg.go.dev/github.com/tmc/vz-macos) | - | What Apple's Virtualization framework can and can't do | Read |
| [The Eclectic Light Company](https://eclecticlight.co/) | - | What happens during a start, launch constraints | Read |
| [khronokernel](https://khronokernel.com/macos/2023/08/18/AS-VM-SERIAL.html) | - | The kernel's console in a virtual Mac | Read |
| [yabai](https://github.com/asmvik/yabai) | MIT | Window lists and events | Read |
| [cua's article on macOS windows](https://github.com/trycua/cua/blob/main/blog/inside-macos-window-internals.md) | - | How the window server keeps windows | Read |
| [iShareScreen](https://github.com/renegadelink/iShareScreen) | AGPL | Showing single windows | Read |
| [macOS-API](https://github.com/BarutSRB/macOS-API) | none | Names of private calls | Read |
| [Apple's Libc, `libdarwin/variant.c`](https://github.com/apple-oss-distributions/Libc/blob/main/libdarwin/variant.c) and [xnu, `kern_sysctl.c`](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/kern_sysctl.c) | APSL 2.0 | How programs learn that they run in recovery, and that launchd stores the answer once | Read |
| [purego](https://github.com/ebitengine/purego) | Apache-2.0 | Calls into macOS's libraries from small Go tools built on Linux, for looking at the guest's programs | Used in tools, not in the app |
| [golang.org/x/arch](https://pkg.go.dev/golang.org/x/arch/arm64/arm64asm) | BSD-3-Clause | Reading which functions a function calls, inside the guest | Used in tools, not in the app |
| [WebKit](https://github.com/WebKit/WebKit), its declarations of private Metal calls and the sandbox of its graphics process | BSD, LGPL-2.1 | `MTLSetShaderCachePath`; the names of the device facts that a program needs to draw | Read |
| [Project Malum](https://github.com/Cam396/ProjectMalum), after [Pectin](https://github.com/Cosmo/pectin) | MIT | What Rosetta takes from Apple's processors, and four test programs that found our wrong PF; services that a machine without Apple's chips can't run; a full macOS disk made on Linux | Read; the test programs built from source and run, not kept in this repo |
| [EL1EVEN](https://github.com/surfine/el1even) | MIT; its kernel patches APSL-2.0, its QEMU patch GPL | macOS 11 in a VM: the kernel's limit for locks, errors in the driver of the virtual card, waits at the start | Read |

More links stand beside each fact in the other files of this folder.
