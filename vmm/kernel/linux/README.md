# Building the kernel on Linux

State on 2026-12-24. Every file of `xnu-11417.140.69` (x86_64, RELEASE) has compiled on Ubuntu with clang 18 through the
same `build-xnu.sh` as on the Mac, in about 5 minutes on 4 cores, but **the linked result can't boot yet**: the last
step uses the wrong linker. Nothing from the Kernel Debug Kit, Xcode or a macOS SDK was installed.

The steps below repeat it from an empty directory up to the DriverKit files, where they stop: see point 1 further down.

    apt-get install clang llvm lld bison flex m4 unifdef original-awk cmake ninja-build python3 git curl
    git clone --depth 1 https://github.com/PureDarwin/PureDarwin
    ./setup.sh /tmp/lx PureDarwin
    /tmp/lx/env.sh ../build-xnu.sh fetch deps headers kernel      # no "check": that stage needs the kit

`setup.sh` writes stand-ins for `xcrun`, `iig`, `ld`, `codesign`, `plutil`, `sw_vers` and three small host tools of
XNU's build, all in `files/`. They are quick ones, written to check that our patches compile.

## Sources

| Part | Repository (`github.com/apple-oss-distributions/`) | Tag | Commit |
|---|---|---|---|
| Kernel | `xnu` | `xnu-11417.140.69` | `43a90889846e00bfb5cf1d255cdc0a701a1e05a4` |
| `mig` | `bootstrap_cmds` | `bootstrap_cmds-138` | `c71d2d72f48995baaea76148f61002e5299841de` |
| Availability headers | `AvailabilityVersions` | `AvailabilityVersions-151` | `80d3cf03b6e9a9eebe90be15bea964dfa10c476e` |
| `libfirehose_kernel.a` | `libdispatch` | `libdispatch-1521.140.2` | `934ff27e48ab7a6ee799442c5f19ebbb990567e8` |
| Trust cache headers | `xnu` (an older tag that still has them) | | `1b191cb58250d0705d8a51287127505aa4bc0789` |

`include/CodeSignature/Entitlements.h` is ours, written to match what the kernel source uses.

## Does anything closed end up in the kernel?

On the Mac, two things do, both from Xcode and neither from the Kernel Debug Kit:

- `libcc_kext.a` (`-lcc_kext`): Xcode's build of LLVM's compiler-rt. The source is open; the file is Apple's binary.
- The output of `iig`, Xcode's closed tool, for the DriverKit interfaces in `iokit/DriverKit`. Its input is open, and the
  generated C++ is compiled into the kernel.

The SDK gives header files only. The kit is read by the `check` stage alone, to compare our kernel with Apple's.
Tightbeam and corecrypto are not linked: corecrypto is a kext, and it is closed, so a Linux run needs another one.

On Linux `libcc_kext` isn't there, and the link didn't miss a symbol from it. For `iig`, see point 1.

## What stops it

1. **`iig`.** The run that compiled everything used the output of Apple's `iig` for these interfaces, found in another
   public repository. We don't ship or use those files here. `setup.sh` takes PureDarwin's generated files instead,
   and they fail in `OSObject.iig.cpp` (`IORPCMessageFromMach`), because they come from a newer XNU. Next step, not
   tried: run PureDarwin's open `iig-tools` on our source's own `.iig` files.
2. **The linker.** `ld64.lld` 18 has no `-kernel` mode. `files/tools/ld` drops `-kernel`, `-segaddr`, `-image_base`,
   `-seg_page_size`, `-alias_list`, `-add_split_seg_info`, `-version_load_command`, `-function_starts` and
   `-no_zero_fill_sections`, and allows undefined symbols, so the output is an ordinary executable at the wrong
   address without the alias exports. PureDarwin says the same of lld in `src/Kernel/xnu/CMakeLists.txt` and builds
   Apple's open-source `ld64` for Linux from `tools/cctools`. That is the next step.
3. **Undefined symbols**, hidden by that wrapper: `IOUserServer::Panic_Impl`, `IOService::CreatePMAssertion_Impl` and
   `ReleasePMAssertion_Impl` (the `iig` files again), `__cxa_atexit`, `__llvm_profile_get_size_for_buffer_internal` and `__llvm_profile_write_buffer_internal`.
4. **Three compiler builtins** that only Apple's clang has: `__builtin_xnu_type_signature`, `_type_summary` and
   `_types_compatible`. `files/tools/clang` defines them as `""`, `0` and `1`, which compiles. PureDarwin's kernel runs
   with a summary of 5 ("plain data") instead of 0; its `pd_apple_builtins.h` explains why. Use that value.
5. **Host tools**: `files/pytools/{kextsymboltool,setsegname}` are stubs, so the symbol sets for kexts are not real.
   Build XNU's own (`SETUP/kextsymboltool`, `SETUP/setsegname`). `codesign`, `iig` and `plutil` are stubs too.

A kernel without Apple's kexts also needs a corecrypto, a platform expert and a root file system. PureDarwin has open
ones for xnu-12377 (macOS 26's), one major version after ours, so starting from its tree may be quicker.
