# Building and starting the kernel on Linux

Our own XNU (`xnu-11417.140.69`, x86_64, RELEASE) builds, links and starts on Linux with nothing of Apple's closed
parts. In QEMU it goes from the first line through `OSKextRemoveKextBootstrap`, `machine_lockdown` and most of
`bsd_init`, and then waits for a root disk. One start takes about a second.

    apt-get install clang-18 llvm-18 lld-18 bison flex m4 unifdef original-awk cmake ninja-build tcsh qemu-system-x86 bc
    conda create -p cctools --override-channels -c conda-forge ld64_osx-64=956.6 cctools_osx-64=1030.6.3
    git clone https://github.com/PureDarwin/PureDarwin          # commit 03eebbd9
    CCTOOLS=$PWD/cctools PUREDARWIN=$PWD/PureDarwin ./build.sh /tmp/k
    SMP=4 ARGS="serial=3 debug=0x8 startup_debug=1" boot/try.sh /tmp/k

`.github/workflows/kernel-linux.yml` does the same on a GitHub Linux runner with KVM.

| | |
|---|---|
| `setup.sh`, `files/` | Stand-ins for `xcrun`, `iig`, `codesign`, `plutil`, `sw_vers` and four host tools of XNU's build |
| `build.sh` | The whole build |
| `open/` | Our code for what Apple keeps closed, and `mkpatch.sh`, which adds it to XNU |
| `boot/mkcollection.py` | Wraps the kernel in a collection (`MH_FILESET`) without drivers; XNU doesn't start without one |
| `boot/mkboot.py`, `boot/stub.c` | A multiboot file with the same hand-over as kcboot (`vmm/hv/src/lib/firmware/kcboot.c`) |
| `boot/try.sh` | One start in QEMU: the serial output, and names for a panic's addresses |

Timings here say nothing about a Mac: other processor features, other hypervisor, no drivers, no disk.

## What stands in for Apple's closed parts

| Apple's | Ours, in `open/` | Not there |
|---|---|---|
| corecrypto | `uvm_crypto.c`, `uvm_prng.c`: hashes, HMAC, AES, ChaCha20-Poly1305, random numbers; `selftest/run.sh` | DES, RSA: they panic |
| pthread | `uvm_pthread.c`: hooks that do nothing | Threads in user space |
| AppleMobileFileIntegrity, AppleImage4, CoreTrust | `uvm_trust.c`: no trust caches, everything allowed | Any real check |
| AppleACPIPlatform, AppleACPICPU, AppleRTC, NVRAM | `uvm_platform.cpp`: counts and starts the processors | ACPI, PCI, device interrupts, clock, sleep |
| `iig`'s output for DriverKit | PureDarwin's generated files, fetched by `setup.sh` | Correct message numbers; two functions are stubs |
| Three compiler builtins | Macros in `files/tools/clang.real` | Allocation zones by type |

Out of reach without Apple's drivers: PCI, disks, APFS and HFS, networking, and so anything after the root disk.

## Licences: run it, don't publish it

The kernel's source is under the Apple Public Source License 2.0. It allows running and publishing our own build, changed
or not. For a published one it asks for:

- the source of our changes, under the same licence, for as long as the binary is out and at least 12 months (2.2c);
- the licence's text with every copy of the source (2.1b), its notice in every changed file, and a note there that
  says what we changed and when (2.2b);
- with a binary alone, a prominent notice in the program and in its documentation that says where the source is (2.3);
- no Apple trademarks in the product's name (10).

XNU's version of the notice adds that the rights may not be used to make unlicensed copies of an Apple operating system
or to get round its licence.

**One part is different.** The 42 corecrypto headers in `EXTERNAL_HEADERS/corecrypto` and two in `osfmk/corecrypto` carry
only Apple's corecrypto licence: internal use, on computers you own or control, to verify security, and no
redistribution. The 37 other files of `osfmk/corecrypto` carry both texts. Every XNU build includes these files, the
one on the Mac too. So no kernel binary goes into an artifact, a cache, a branch or an image until these files are
replaced with our own. This is a reading of the texts, not legal advice.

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
