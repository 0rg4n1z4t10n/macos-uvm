# Building and starting the kernel on Linux

Our own XNU (`xnu-11417.140.69`, x86_64, RELEASE) builds, links and starts on Linux with nothing of Apple's closed
parts. In QEMU, with KVM or without, it goes from the first line through `OSKextRemoveKextBootstrap`,
`machine_lockdown` and `bsd_init` to process 1, a small program of ours on a disk in memory. That program prints, reads
sysctls, forks, waits and restarts the machine.

    apt-get install clang-18 llvm-18 lld-18 bison flex m4 unifdef original-awk cmake ninja-build tcsh qemu-system-x86 bc
    conda create -p cctools --override-channels -c conda-forge ld64_osx-64=956.6 cctools_osx-64=1030.6.3
    git clone https://github.com/PureDarwin/PureDarwin          # commit 03eebbd9
    CCTOOLS=$PWD/cctools PUREDARWIN=$PWD/PureDarwin ./build.sh /tmp/k
    CCTOOLS=$PWD/cctools init/build.sh /tmp/k/init
    SMP=4 INIT=/tmp/k/init boot/try.sh /tmp/k

`.github/workflows/kernel-linux.yml` does the same on a GitHub Linux runner with KVM and publishes the kernels as a pre-release named
`test-kernel-` and a hash of what went into them. Nothing has to be built to use them:

    publish/fetch.sh /tmp/k both ours contiguous             # /tmp/k/kernel, /tmp/k/init and /tmp/k/NAME/kernel
    SMP=4 INIT=/tmp/k/init boot/try.sh /tmp/k

`both` has patches 0001 and 0003 of `../patches`, `ours` those and `proposals/*.patch`, `contiguous` a test. For a checkout with other sources than
the published ones, say which with `TAG=test-kernel-...`.

| | |
|---|---|
| `setup.sh`, `files/` | Stand-ins for `xcrun`, `iig`, `codesign`, `plutil`, `sw_vers` and four host tools of XNU's build |
| `build.sh` | The whole build |
| `open/` | Our code for what Apple keeps closed, and `mkpatch.sh`, which adds it to XNU |
| `publish/` | Packs the kernels with source and notices, checks them, gets them |
| `boot/mkcollection.py` | Wraps the kernel in a collection (`MH_FILESET`) without drivers; XNU doesn't start without one |
| `boot/mkboot.py`, `boot/stub.c` | A multiboot file with the same hand-over as kcboot (`vmm/hv/src/lib/firmware/kcboot.c`) |
| `init/` | Process 1: a static program without a C library |
| `variant.sh`, `boot/bench.py` | A changed kernel, and its timing against others |
| `boot/try.sh`, `boot/vmm-try.sh` | One start in QEMU (with names for a panic's addresses) or in our VMM |
| `old/` | The same for the kernels of older macOS versions |
| `boot/touched.py` | Which memory each step of the start writes to first |
| `proposals/vmm.diff` | For our VMM: memory used ahead of time by the processors that wait, fewer exits per interrupt and per timer ([MEMORY-SETUP.md](MEMORY-SETUP.md)) |
| `PCI.md`, `count-pci.py` | What PCI and ACPI cost before the disk's driver starts |
| `collection/` | Tests of that against XNU's own code, made-up kext lists, `kclist.py` for a real one |

Timings here say nothing about a Mac: other processor features, other hypervisor, no drivers, no disk.

## Time a change

    ./variant.sh /tmp/k mine my-change.patch                  # /tmp/k/mine/kernel, seconds instead of minutes
    SMP=4 MEM=4096 boot/bench.py compare --init /tmp/k/init --rounds 20 unchanged=/tmp/k mine=/tmp/k/mine
    SMP=4 MEM=4096 boot/bench.py profile --init /tmp/k/init /tmp/k/mine

`compare` starts the kernels in rotating order and prints the time between marks in the serial output and, with KVM and
readable `/sys/kernel/debug/kvm`, the exits. It also counts the guest memory each kernel has touched, which holds for any
hypervisor. `profile` stops the guest a few hundred times per start and reads each
processor's stack. Only differences within one run count, and a Mac has the last word.

`proposals/` holds changes of ours that were timed here only, and [BOOT-COST.md](BOOT-COST.md) what they save. Each stays off without its boot argument.

## What stands in for Apple's closed parts

| Apple's | Ours, in `open/` | Not there |
|---|---|---|
| corecrypto's headers | `corecrypto/`, `corecrypto-internal/` (see the licences below) | What XNU doesn't use |
| corecrypto | `uvm_crypto.c`, `uvm_prng.c`: hashes, HMAC, AES, ChaCha20-Poly1305, random numbers; `selftest/run.sh` | DES, RSA: they panic |
| pthread | `uvm_pthread.c`: hooks that do nothing | Threads in user space |
| AppleMobileFileIntegrity, AppleImage4, CoreTrust | `uvm_trust.c`: no trust caches, everything allowed | Any real check |
| AppleACPIPlatform, AppleACPICPU, AppleRTC, NVRAM | `uvm_platform.cpp`: counts and starts the processors | ACPI, PCI, device interrupts, clock, sleep |
| `iig`'s output for DriverKit | PureDarwin's generated files, fetched by `setup.sh` | Correct message numbers; two functions are stubs |
| Three compiler builtins | Macros in `files/tools/clang.real` | Allocation zones by type |

The disk in memory is XNU's own `md0`, and the file system on it is XNU's own `mockfs`, a build option that shows the whole
disk as `/sbin/launchd`. `mkpatch.sh` turns it on and fixes two faults in it.

Out of reach without Apple's drivers: PCI, disks, APFS and HFS, networking. Apple's `launchd` and `dyld` stay on Macs by
the rule above, and would need the real pthread too.

## Licences

The kernel's source is under the Apple Public Source License 2.0. It allows running and publishing our own build, changed
or not. For a published one it asks for:

- the source of our changes, under the same licence, for as long as the binary is out and at least 12 months (2.2c);
- the licence's text with every copy of the source (2.1b), its notice in every changed file, and a note there that
  says what we changed and when (2.2b);
- with a binary alone, a prominent notice in the program and in its documentation that says where the source is (2.3);
- no Apple trademarks in the product's name (10).

XNU's version of the notice adds that the rights may not be used to make unlicensed copies of an Apple operating system
or to get round its licence.

**One part of the source is different.** The 42 corecrypto headers in `EXTERNAL_HEADERS/corecrypto` and two in
`osfmk/corecrypto` carry only Apple's corecrypto licence: internal use, on computers you own or control, to verify
security, and no redistribution. The 37 other files of `osfmk/corecrypto` carry both texts. An unchanged XNU build
includes the 44, the one on the Mac too.

`mkpatch.sh` takes them out and puts 24 of our own in their place. `open/corecrypto/` replaces
`EXTERNAL_HEADERS/corecrypto`, and the two files of `open/corecrypto-internal/` go over the ones of the same name in
`osfmk/corecrypto`. They hold the names, layouts and constants that XNU's open files use, and nothing more.
`open/corecrypto/check.sh XNU BUILD` compares them with Apple's: 587 facts about layouts and 69 macros are the same, and
of 368 object files 366 come out byte for byte the same; the other two swap bytes with a compiler builtin instead.
That covers x86_64 only. They were written with Apple's headers at hand to check against, so this is not a clean-room
rewrite in the strict sense.

**Published since 24 December 2026**, by decision of the project's owner. Only kernels built here on Linux go out, never the Mac's build, which uses Apple's
Kernel Debug Kit. `publish/pack.py` puts what the licence asks for next to them:

- all files we changed or added, in full, each with a note of what it is and the date, and the licence's notice where it was missing;
- the licence, the notices of other authors whose code is in the kernel, and `publish/NOTICE.md`, which says where the source is. The kernel says so too when it starts;
- a name without Apple's trademarks.

`publish/check.py` stops it if one of the 44 headers is anywhere in the source tree or among the files the compiler read, by content. `mkpatch.sh`'s
output still quotes the headers it removes, so it stays on the machine. Keep a pre-release up for at least 12 months. This is a reading of the texts, not legal advice.

## Sources

| Part | Repository (`github.com/apple-oss-distributions/`) | Tag | Commit |
|---|---|---|---|
| Kernel | `xnu` | `xnu-11417.140.69` | `43a90889846e00bfb5cf1d255cdc0a701a1e05a4` |
| `mig` | `bootstrap_cmds` | `bootstrap_cmds-138` | `c71d2d72f48995baaea76148f61002e5299841de` |
| Availability headers | `AvailabilityVersions` | `AvailabilityVersions-151` | `80d3cf03b6e9a9eebe90be15bea964dfa10c476e` |
| `libfirehose_kernel.a` | `libdispatch` | `libdispatch-1521.140.2` | `934ff27e48ab7a6ee799442c5f19ebbb990567e8` |
| Trust cache headers | `xnu` (an older tag that still has them) | | `1b191cb58250d0705d8a51287127505aa4bc0789` |

`include/CodeSignature/Entitlements.h` is ours, written to match what the kernel source uses.
Nothing from the Kernel Debug Kit, Xcode or a macOS SDK is used. The linker is Apple's open-source ld64, built by
conda-forge.
