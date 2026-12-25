# What the VMM under vmm/ builds on

For docs/credits.md. "Adapted" means code of the project is in this tree, changed; "used" means our CI fetches or runs it
without copying it here; "read" means we studied it and wrote our own.

| What | Where | Licence | How |
|---|---|---|---|
| HyperKit (Docker), itself from xhyve | github.com/moby/hyperkit | BSD (vmm/hv/LICENSE.hyperkit, and each file's header) | adapted: vmm/hv is HyperKit's VMM on Hypervisor.framework, changed throughout |
| xhyve | github.com/machyve/xhyve | BSD | adapted, through HyperKit |
| bhyve (FreeBSD) | github.com/freebsd/freebsd-src, usr.sbin/bhyve and sys/amd64/vmm | BSD | adapted, through xhyve and HyperKit: devices, the virtio and AHCI emulation, the APIC and timer code |
| bhyve UEFI firmware, OVMF and the rest of EDK II | github.com/tianocore/edk2 | BSD-2-Clause-Patent | used: built by vmm/firmware for the firmware start and for the Virtualization framework tests |
| OpenCore | github.com/acidanthera/OpenCorePkg | BSD-3-Clause | used: the firmware start before our own kernel loader (vmm/opencore) |
| OSX-KVM | github.com/kholia/OSX-KVM | see its repository | used: CI fetches its OVMF builds and OpenCore tree for the QEMU comparison (vmm.yml) |
| XNU, Apple's published kernel source | github.com/apple-oss-distributions/xnu | APSL 2.0 | read: what kcboot.c changes in the stock kernel (shared region, commpage, code signing, page setup) was found by reading it; the kernel thread also builds it |
| Apple's kernel debug kits, Dortania's copy | github.com/dortania/KdkSupportPkg | Apple's licence | used: symbol names on a Mac, after checking Apple's signature; nothing of it is kept |
| Virtio specification | docs.oasis-open.org/virtio | OASIS | read: block, network, console, vsock and the PCI transport |
| FUSE and virtio-fs protocol, Linux kernel headers | kernel.org, include/uapi/linux/fuse.h | GPL-2.0 WITH Linux-syscall-note OR BSD-2-Clause | read: vmm/hv/src/lib/fuse_server.c is written from the protocol (KVM thread) |
| Linux KVM API | kernel.org, Documentation/virt/kvm | GPL-2.0 | read: vmm/hv/linux runs the same VMM on KVM for the Linux runners (KVM thread) |
| Apple's chunklist format | Apple's recovery downloads; public write-ups of the format | — | read: vmm/ci/chunklist.py checks Apple's signature on BaseSystem.chunklist and each chunk |
| PureDarwin | github.com/PureDarwin/PureDarwin | see its repository | used: the kernel thread's build of our own XNU (vmm-linux.yml) |
| HFS+, Apple's published source and the volume format | github.com/apple-oss-distributions/hfs (read in PureDarwin's copy); Apple's Technical Note TN1150 | APSL 2.0; Apple's documentation | read: vmm/hostbase/hostfs.c writes the volume and its journal, vmm/guest/writable.c mounts it for writing and turns the journal on |
| hfsprogs (Apple's fsck_hfs and newfs_hfs for Linux) | packages.debian.org/hfsprogs, from Apple's diskdev_cmds | APSL, parts MIT | used: the Linux checks run its fsck.hfsplus on what hostfs wrote (vmm/hostbase/test_hostfs.py) |
| Linux, as a guest and on the runners | kernel.org, Ubuntu's kernel packages | GPL-2.0 | used: vmm/kvm starts it in our VM to test each device; its hfsplus driver writes to a hostfs volume in a test |
| BusyBox | busybox.net, Ubuntu's package | GPL-2.0 | used: the programs in the Linux guest of the tests (vmm/kvm) |
| QEMU, with SeaBIOS and iPXE | qemu.org | GPL-2.0 and others | used: runs the same Linux and test guests, to tell a wrong check from a wrong VMM (vmm-linux-reference.yml) |
| LLVM: clang, libFuzzer, the sanitizers, the blocks runtime | llvm.org, Ubuntu's packages | Apache-2.0 WITH LLVM-exception; the blocks runtime MIT or UIUC | used: builds the VMM on Linux, vmm/hv/tests and its fuzzing |
| Zig's C compiler | ziglang.org (python3's ziglang package) | MIT | used: builds the guest's programs for macOS on Linux (vmm/guest/Makefile) |
| Docker's command line | docs.docker.com/reference/cli/docker | see the page | read: what `-p`, `-v` and the other options of `docker run` do (docs/docker-run.md) |
