# Our own macOS kernel

Builds Apple's public XNU (`xnu-11417.140.69`, the base of recovery 15.8.3's kernel) for x86_64, makes a kernel
collection with it and the drivers our VM needs, and boots macOS recovery on it in `uvm-vmm`. It booted unmodified
for the first time on 2026-12-24: run 51498685485, `own-a` (branch `vmm-logs/51498685485-kernel`).

Everything here runs on a GitHub Intel runner. Apple's debug kit, the kernel and the collections stay on the runner:
they are never uploaded, cached or logged.

## Repeat the first boot

    export OUT=$PWD/out; mkdir -p $OUT/kc $OUT/log; cd $OUT; K=$OLDPWD/vmm/kernel CI=$OLDPWD/vmm/ci
    make -C ../vmm/hv
    $K/kdk.sh | tee kdkroot.txt; . ./kdkroot.txt; export KDKROOT          # stops if Apple didn't sign the kit
    $CI/trial.sh first REBUILD=1 PID1=1 FB=0 NET=1 VSOCK=1 SMC=1 VMM_FLAGS=-W   # makes the recovery disk
    WORK=$OUT/xnu-work $K/build-xnu.sh                                   # 8 to 10 minutes; prints KERNEL=...
    python3 $K/kcset.py $KDKROOT $K/sets/minimal.txt --out kc/minimal.txt
    $K/mkkc.sh KERNEL kc/minimal.txt kc/own.kc
    $CI/vm-down.sh; $K/kc.sh put vm/uvmrec.cdr kc/own.kc
    $CI/trial.sh own PID1=1 FB=0 NET=1 VSOCK=1 SMC=1 VMM_FLAGS=-W BOOT_ARGS="serial=3 -unsafe_kernel_text"

`FW` and `OSXKVM` must point at the firmware and the OpenCore files, as in `.github/workflows/kernel.yml`.
`own-a` used the drivers that a normal boot loads (`kmutil showloaded` in the guest) in place of `sets/minimal.txt`;
`live/401.sh` does it from an empty runner, with patches 0001 and 0002.

`kcboot-trace.sh` builds the kernel with `patches/0100-*` (prints around the removal of the kext bootstrap, and every
5 s what each kernel thread waits for), makes a collection with all of recovery's drivers and starts it with `kcboot`. It needs the kit (`kdk.sh`) and a recovery disk (`vm-up.sh` once) in the output directory.

- AppleRTC panics in some boots, with Apple's kernel too, when the VM's clock has 128 bytes of memory. The VMM has
  given it 256 since 3f49db7. `SMC=1` leaves out OpenCore's VirtualSMC and Lilu.
- Stop the VM before `kc.sh put`, or the old collection stays on the disk.

## Direct boot

`uvm-vmm -f kcboot` starts a collection with our kernel without firmware, OpenCore or boot.efi, up to a shell
(run 51527756360, `kcboot-trace`, 2026-12-24). Apple's kernel stops there, with recovery's own collection and with only the drivers we load (`306.log`): a destructor
inside `OSKext::removeKextBootstrap` calls `bootstrapPublishPlatformData`, which waits for a service that never appears
(found by the VMM thread's thread dump). The public source has no such function, so our kernel doesn't stop, and doesn't
publish whatever that function publishes; `live/405.sh` lists the difference. `direct.sh` has the helpers for timed boots.

## Measured changes

Firmware path, 4 GB, 4 processors, `serial=3`, three boots each in rotated order on one runner (run 51527756360, `305.log`),
seconds from the kernel's first line:

| Kernel | to process 1 | to the shell |
|---|---|---|
| Unmodified | 8.41 (8.20 to 8.59) | 15.71 (15.21 to 16.01) |
| 0001 whole strings to the serial port, 0002 | 6.26 (5.70 to 6.99) | 12.04 (11.59 to 12.79) |
| The same and 0003 | 6.27 (5.37 to 6.85) | 11.88 (11.01 to 12.56) |

0001 holds in every round. It speeds up printing only, so expect little from it with `serial=0`. 0003 adds nothing that three
boots can show. On the firmware path the kernel sits at a random address and frees all memory below it page by page (505 and
571 MB in two boots, `pmap_lowmem_finalize`); the direct boot has no such gap.

With the direct boot and `serial=3`, setting up memory is 3.4 of the 5.2 s between the kernel's first line and process 1
(`serial-warm-2.log`, run 51538120331): `pmap_startup` 1.92 s, the tables of `pmap_init` 1.46 s. Both are first writes to
memory that the Mac hasn't given the VM yet. Patch 0004 adds two boot arguments against it, not timed yet:
`uvm_early_mb=N` sets up the page structs of the first N MB and leaves the rest to the kernel's own background step, and
`uvm_zero_ram=1` doesn't clear the tables. The second is only right with the direct boot, where all of memory starts as zero.

`build-xnu.sh` uses open replacements for Apple's corecrypto headers (`linux/open/corecrypto`), whose licence allows no
redistribution. `APPLE_CORECRYPTO=1` keeps Apple's, for comparing.

## Files

| | |
|---|---|
| `kdk.sh` | Downloads the Kernel Debug Kit, checks Apple's signature, installs it |
| `build-xnu.sh` | Builds XNU; `PATCHES` and `VARIANT` for a changed one. `check-kernel.py` compares the result with Apple's: exported symbols and shared structs |
| `patches/` | Our changes to XNU |
| `kcset.py`, `sets/` | Driver lists, and what they depend on |
| `mkkc.sh`, `kc.sh` | Make a collection; read it from or write it to a recovery disk |
| `kcinfo.py`, `kcplist.py` | What a collection holds |
| `cmp-types.py`, `panicsym.py` | Compare C++ classes of two kernels; name a panic's addresses |
| `live/` | Scripts of the current session on a runner |
| `BOOT-STAGES.md` | What each second of the kernel's start goes to |

Not in the public source, and so missing from our kernel's exports: the Tightbeam library (`_tb_*`), the metaclasses of
six Skywalk classes, and three functions (`patches/0002` adds two). None of the drivers we load needs them.
