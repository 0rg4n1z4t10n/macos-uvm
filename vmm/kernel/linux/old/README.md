# Kernels of older macOS versions on Linux

Do our direct entry into the kernel and the VMM's changes to it work with older macOS versions? Apple's own kernels stay on Macs, so this asks
kernels built from Apple's public source, with our stand-ins for the closed parts (`../README.md`). `.github/workflows/kernel-old.yml` builds them and starts them
in `uvm-vmm` on GitHub's Linux runners with KVM, up to our own process 1 and its restart.

| macOS | Source | Build, 4 processors | Starts in `uvm-vmm` with KVM | |
|---|---|---|---|---|
| 10.15.7 | `xnu-6153.141.1` | 4.5 minutes | 186 of 186 | [10.15](10.15/README.md) |
| 10.13.6 | `xnu-4570.71.2` | 2 minutes | 186 of 186 | [10.13](10.13/README.md) |
| 10.9.5 | `xnu-2422.115.4` | 1.5 minutes | 124 of 124 | [10.9](10.9/README.md) |

Run [51735314392](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51735314392), 25 December 2026, on AMD EPYC runners. The kernel saw a Penryn, an Ivy Bridge (`UVM_VMM_CPU_MODEL=306a9`) and,
but for 10.9, which doesn't know it, a Coffee Lake (`906ea`, GitHub's Macs). Not covered: Apple's drivers, launchd, disks, the network, and Apple's compiler, whose
code the VMM's changes have to recognize. A Mac has the last word.

    CCTOOLS=$PWD/cctools old/10.13/build.sh /tmp/k13 && CCTOOLS=$PWD/cctools init/build.sh /tmp/k13/init
    VMM=uvm-vmm-core old/test.sh /tmp/k13 306a9                # 62 starts; a VMM with the patches of old/vmm

- `test.sh` starts the plain kernel, and one with drivers inside as Apple packs them up to 10.15: `../boot/mkprelink.py` adds a driver of ours, the kernel copies it to the
  address it was linked for, and it prints from there. Then each change of the VMM alone, and all of `direct-boot.sh`'s defaults together.
- `vmm/` holds the patches for the VMM at `f766c9e4`: those of the versions thread (0001 to 0007) and what this work added (0008 to 0011).

## What the older kernels need from us

| | Up to | Why |
|---|---|---|
| A processor model they know | 10.15 | Otherwise `Unsupported CPU`, a panic before there is a console. 10.9 knows up to Haswell, 10.13 and 10.15 up to Kaby Lake and Coffee Lake (model 158) |
| `debug=8` beside `serial=3` | 10.14 | Nothing else opens the serial port of a release kernel. Without it the whole start is silent, and it looks as if the kernel never ran |
| `keepsyms=1` | 10.15 | The kernel copies `__LINKEDIT` out and back at the end of its start. `UVM_VMM_LINKEDIT=0` adds it for them, since that segment can't be left out there |
| One driver for `IOResources` | all | Without any, the root device is only looked for after 30 seconds (`!BSD` in the log). A trimmed list of drivers must keep one |
| Both frequencies in CPUID leaf 0x40000010 | all | Otherwise a division by zero before there is a console. `uvm-vmm` gives them |

When a kernel ends before it prints, `UVM_VMM_STACK=1` shows where each processor was; `llvm-symbolizer` or `panicsym.py` name the addresses.

## Which of the VMM's changes they take

| | 10.15 | 10.13 | 10.9 |
|---|---|---|---|
| `FRESH_MEMORY` (`pmap_init`) | yes | yes | yes |
| `FRESH_TABLES` | yes | yes | yes |
| `KEEP_KLD` | with patch 0008 | same | same |
| `CLOCK_LATER` | yes | yes | yes |
| `LAZY_TIMER` | yes | yes | yes |
| `SET=vm_page_bucket_count` | yes | yes | yes |
| `SET=preheat_min_bytes` | yes | yes | no such variable |
| `TRIM`, `KEXTS` | the list of drivers gets shorter, their code stays: the kernel frees it | same | same |
| `PAGE_CHUNK`, `PAGES_LATER`, `delay_above_gb` | yes | **no**, came with 10.14 | **no** |
| `FAST_IPI` | with patch 0011: the wait is there on every APIC, the call in it goes | same | same |
| `FRESH_PANIC`, `WHOLE_NEST` | nothing to change: a small static buffer, a smaller region | same | same |
| `LINKEDIT=0` | as `keepsyms=1`, with patch 0010 | same | same |

A change that doesn't find its place leaves the kernel as it is and says so. Apple's compiler may have made other code than clang 18, so on a Mac read the `kcboot:` lines.

### What they save

Accesses to devices from the first instruction to process 1, 4 processors, each column with those before it. On GitHub's Macs each costs 70 to 100 µs, and a start takes about as long as its exits
(`../MEMORY-SETUP.md`). Median of 10 starts, same run:

| | As it is | `FAST_IPI` | `LAZY_TIMER` | `keepsyms=1` |
|---|---|---|---|---|
| 10.15 | 1,219 | 1,008 | 611 | 544 |
| 10.13 | 2,716 | 1,824 | 1,390 | 448 |
| 10.9 | 1,972 | 1,212 | 1,036 | 328 |
| 10.13, time under KVM | 714 ms | 677 ms | 664 ms | 621 ms |

So `keepsyms=1` and `FAST_IPI` belong in the defaults for 10.9 to 10.15: by these counts 0.05 to 0.2 s on a GitHub Mac (estimate). The old kernels give memory back page by page, with an interrupt to
every processor for each page, which is why the two help them more than 15.6. `LAZY_TIMER` stays off, as for 15.6.

**Up to 10.13 nothing can put off the set-up of memory**, the largest cost of a start on GitHub's Macs (`../MEMORY-SETUP.md`). There the VM's size decides: 2 GB cost half of 4.
