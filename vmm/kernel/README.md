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
`live/201.sh` to `205.sh` do it from an empty runner, and add the patched kernels.

`kcboot-trace.sh` builds the kernel with `patches/0100-*` (prints around the removal of the kext bootstrap, and every
5 s what each kernel thread waits for), makes a collection with all of recovery's drivers and starts it with `kcboot`
(`live/203.sh`). It needs the kit (`kdk.sh`) and a recovery disk (`vm-up.sh` once) in the output directory.

- AppleRTC panics in some boots, with Apple's kernel too, when the VM's clock has 128 bytes of memory. The VMM has
  given it 256 since 3f49db7. `SMC=1` leaves out OpenCore's VirtualSMC and Lilu.
- Stop the VM before `kc.sh put`, or the old collection stays on the disk.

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
