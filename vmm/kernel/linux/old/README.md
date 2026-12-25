# Kernels of older macOS versions on Linux

Do our direct entry into the kernel and the VMM's changes to it work with older macOS versions? Apple's own kernels stay on Macs, so this asks
kernels built from Apple's public source, with our stand-ins for the closed parts (`../README.md`). `.github/workflows/kernel-old.yml` builds them and starts them
in `uvm-vmm` on GitHub's Linux runners with KVM, up to our own process 1 and its restart.

| macOS | Source | Build, 4 processors | Starts in `uvm-vmm` with KVM | |
|---|---|---|---|---|
| 14.6 | `xnu-10063.141.1` | 6 minutes | 120 of 120 | [14](14/README.md) |
| 13.6 | `xnu-8796.141.3` | 5 minutes | 120 of 120 | [13](13/README.md) |
| 12.7 | `xnu-8020.140.41` | 5 minutes | 120 of 120 | [12](12/README.md) |
| 11.7 | `xnu-7195.141.2` | 3 to 4.5 minutes | 120 of 120 | [11](11/README.md) |
| 10.15.7 | `xnu-6153.141.1` | 4.5 minutes | 186 of 186 | [10.15](10.15/README.md) |
| 10.13.6 | `xnu-4570.71.2` | 2 minutes | 186 of 186 | [10.13](10.13/README.md) |
| 10.9.5 | `xnu-2422.115.4` | 1.5 minutes | 124 of 124 | [10.9](10.9/README.md) |

Run [51764823028](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51764823028), 25 December 2026, with the VMM at `f3632680` (branch `claude/project-thread-zzi2w0`) and the patch in `vmm/`. The kernel saw a Penryn, an Ivy Bridge (`UVM_VMM_CPU_MODEL=306a9`) and,
but for 10.9, which doesn't know it, a Coffee Lake (`906ea`, GitHub's Macs). Not covered: Apple's drivers, launchd, disks, the network, and Apple's compiler, whose
code the VMM's changes have to recognize. A Mac has the last word.

    CCTOOLS=$PWD/cctools old/10.13/build.sh /tmp/k13 && CCTOOLS=$PWD/cctools init/build.sh /tmp/k13/init
    VMM=uvm-vmm-core old/test.sh /tmp/k13 306a9                # 62 starts; a VMM with the patches of vmm/

- `test.sh` starts the plain kernel, and one with drivers inside as Apple packs them up to 10.15: `../boot/mkprelink.py` adds a driver of ours, the kernel copies it to the
  address it was linked for, and it prints from there. Then each change of the VMM alone, and all of `direct-boot.sh`'s defaults together.
- From 11 on the kernel starts from a collection, as Apple ships it, but with our kernel alone in it: how the VMM leaves kexts out is only tested with an empty one.
- Each start also has to show that three waits of 100 ms in process 1 last that long by the processor's clock, so that the kernel's clock and its timer are right. The times at which lines arrive
  say less: with 4 processors the kernel's text waits in a buffer, up to 0.1 s on some runners.
- In QEMU leave out `startup_debug=1`, one of `../boot/try.sh`'s defaults, when time counts: from 12 on it prints 2,000 lines, 4 to 7 seconds on GitHub's runners (`ARGS="serial=3 debug=8"`).
- `common/` is not a version, but what 13 and 14 share. 12 is built by 11's scripts, and 11 uses some of 10.15's.

## The race for the commpage

`test-commpage.sh` shows a rare panic of Apple's source, from 10.13 to 15.6, and the VMM's change against it (`UVM_VMM_COMMPAGE`, entry 48 of `docs/boot-decisions.md`): with the kernel held at the
worst moment each start panics without the change and none with it, and so do some in a crowd of 32 starts. The workflow does this for all but 10.9, which has no such code, and for the published test kernel of 15.6.
`../boot/as-loaded.py` writes the kernel as the VMM loads it to a file, so that the VMM's changes can be tried without KVM (`RAW=1 ../boot/try.sh`).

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

| | 11 to 14 | 10.15 | 10.13 | 10.9 |
|---|---|---|---|---|
| `FRESH_MEMORY` (`pmap_init`) | yes | yes | yes | yes |
| `FRESH_TABLES` | yes | yes | yes | yes |
| `KEEP_KLD` | yes | yes | yes | yes |
| `CLOCK_LATER` | yes | yes | yes | yes |
| `LAZY_TIMER` | yes | yes | yes | yes |
| `SET=vm_page_bucket_count` | yes | yes | yes | yes |
| `SET=preheat_min_bytes` | yes | yes | yes | no such variable |
| `TRIM`, `KEXTS` | yes | the list of drivers gets shorter, their code stays: the kernel frees it | same | same |
| `PAGE_CHUNK`, `PAGES_LATER`, `delay_above_gb` | yes | yes | **no**, came with 10.14 | **no** |
| `FAST_IPI` | yes | the wait is there on every APIC, the call in it goes | same | same |
| `FRESH_PANIC` | nothing found to change | same | same | same |
| `WHOLE_NEST` | 12 to 14: one of its two places. 11: none | nothing to change: a smaller region | same | same |
| `LINKEDIT=0` | yes | as `keepsyms=1` | same | same |

A change that doesn't find its place leaves the kernel as it is and says so. Apple's compiler may have made other code than clang 18, so on a Mac read the `kcboot:` lines.

### What they save

Accesses to devices from the first instruction to process 1, 4 processors, each column with those before it. On GitHub's Macs each costs 70 to 100 µs, and a start takes about as long as its exits
(`../MEMORY-SETUP.md`). Median of 10 starts, in runs [51735314392](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51735314392) (10.x) and
[51746662615](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51746662615):

| | As it is | `FAST_IPI` | `LAZY_TIMER` | `keepsyms=1` |
|---|---|---|---|---|
| 14 | 1,834 | 1,387 | 826 | 835 |
| 13 | 1,548 | 1,222 | 668 | 658 |
| 12 | 1,782 | 1,362 | 810 | 794 |
| 11 | 1,396 | 1,046 | 580 | 572 |
| 10.15 | 1,219 | 1,008 | 611 | 544 |
| 10.13 | 2,716 | 1,824 | 1,390 | 448 |
| 10.9 | 1,972 | 1,212 | 1,036 | 328 |
| 10.13, time under KVM | 714 ms | 677 ms | 664 ms | 621 ms |

So `keepsyms=1` and `FAST_IPI` belong in the defaults for 10.9 to 10.15: by these counts 0.05 to 0.2 s on a GitHub Mac (estimate). The old kernels give memory back page by page, with an interrupt to
every processor for each page, which is why the two help them more than 15.6. From 11 on `keepsyms=1` saves nothing. `LAZY_TIMER` stays off, as for 15.6; waits of 100 ms last 102 to 107 ms with it,
as without.

**Up to 10.13 nothing can put off the set-up of memory**, the largest cost of a start on GitHub's Macs (`../MEMORY-SETUP.md`). There the VM's size decides: 2 GB cost half of 4.
