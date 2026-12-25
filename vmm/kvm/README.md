# Testing uvm-vmm on Linux/KVM

CI: `.github/workflows/vmm-linux.yml` runs on every push that changes `vmm/hv` or `vmm/kvm`, on GitHub's free Linux
runners, for each branch that has the file. `vmm-linux-reference.yml` runs the same guests on QEMU when the guests change.

| Path | What |
| --- | --- |
| `probe/kvmprobe.c` | prints KVM's capabilities, runs a real-mode VM without an in-kernel irqchip |
| `local-kvm.sh` | runs a command where `/dev/kvm` exists, on a machine without it |
| `load.py` | nine disks, hundreds of connections, stops in the middle of writes, many starts with every device |
| `starts.py` | starts a firmware or our own XNU many times and counts the good ones |
| `fetch-kernel.sh` | downloads and unpacks Ubuntu's kernel into `~/.cache/uvm-kvm` |

## GitHub's Linux runners (ubuntu-latest, 2026-12-24)

- `/dev/kvm` is there, `crw-rw---- root kvm`, and the runner user is not in
  that group. A udev rule (`MODE="0666"`) plus `udevadm trigger` opens it.
- First run: Xeon 6975P-C on AWS, 4 CPUs, 16 GB, kernel 7.0.0-1021-aws, `kvm_intel`
  with nested, EPT, unrestricted guest, APICv and vNMI on. The runner is itself a
  VM, so every exit goes through the outer hypervisor. Other runs may land on
  other hosts, AMD included; the probe job prints which.

| Capability | Runner | local-kvm.sh |
| --- | --- | --- |
| USER_MEMORY, READONLY_MEM, IRQCHIP, SPLIT_IRQCHIP | yes | yes |
| X86_USER_SPACE_MSR, X86_MSR_FILTER, IMMEDIATE_EXIT | yes | yes |
| SYNC_REGS | 7 (regs, sregs, events) | 7 |
| TSC_CONTROL, VM_TSC_CONTROL | yes | no |
| GET_TSC_KHZ | yes (2700000) | yes (2700013) |
| X2APIC_API | 15 | 3 |
| NR_VCPUS / MAX_VCPUS | 4 / 4096 | CPUs of the VM / 4096 |
| NR_MEMSLOTS | 32764 | 32764 |
| EXCEPTION_PAYLOAD, X86_TRIPLE_FAULT_EVENT, VCPU_EVENTS, DEBUGREGS, XCRS | yes | yes |
| XSAVE2 | 4096 | 4096 |
| X86_DISABLE_EXITS | 31 | 15 |

| Timing | Runner | local-kvm.sh |
| --- | --- | --- |
| KVM_CREATE_VM | 0.1-0.16 ms | 30 ms |
| vCPU, memory slot, registers | 0.5 ms | 37 ms |
| first exit | 1.1 ms (8.5 ms on the first VM) | 15 ms |
| one `out` exit to user space and back | 10.5 us | 46 us |

At 10.5 us an exit, port and MMIO accesses cost several times what they do on
bare metal, so timings on the runners say little about a Mac.

## local-kvm.sh

    vmm/kvm/local-kvm.sh [-c cpus] [-m megabytes] [-t seconds] [-v] command [args...]

Boots Ubuntu's kernel in QEMU TCG, whose `max` CPU emulates AMD SVM, loads
`kvm_amd`, mounts this machine's `/` over 9p and runs the command in the same
folder. A command starts after about 4 s. Needs `qemu-system-x86`,
`busybox-static`, `cpio`, `kmod`, `zstd` and root (for the 9p mount).

Compiling in there is about 20 times slower than outside, so build first: run
`testkernel.sh -o FOLDER` once outside and again inside with the same folder.
An interrupt that waits when the guest runs `sti; hlt` sometimes arrives before
the `hlt` there, which then sleeps until the next one (the test kernel's
`sti-hlt-pending`); the runners' CPUs do not do that.

It loads `kvm_amd` with `npt=0`: with nested paging a guest that starts in real
mode never leaves `KVM_RUN` (QEMU 8.2.2, same with one CPU).

## Test kernel

    vmm/kvm/testkernel.sh [-b qemu|uvm] [-c cpus] [-m megabytes] [-n starts] [-j jobs] [-a arguments]

A freestanding multiboot kernel (`testkernel/`, builds with gcc or clang and no
other files) that uses what a guest uses of a VMM: CPUID, exceptions, MSRs,
port and MMIO instruction forms, local APIC, IO-APIC, 8259, PIT, RTC, HPET, PM
timer, PCI, a virtio-rng with INTx and MSI-X, and up to 32 CPUs. It prints
`ok`, `FAIL` or `skip` with a name per check, then `DONE pass= fail= skip=`, and
turns the VM off over ACPI. An interrupt that never comes or an unexpected
exception fails its check and the rest still runs.

Arguments: `only=smp-*,pci-enumerate`, `skip=...`, `quiet` (failures only),
`stay` (halt at the end instead of turning off), `noform=movd_load` (leave out an
MMIO instruction form), `kvm` (the host's KVM emulates MMIO, which knows no
`movd`, `movss` and `movq`; found by itself under QEMU), `robust` (also do odd things
a VMM has to survive: narrow register writes, unusual 8254 and 8259 modes).

`-d` starts it as uvm-vmm starts macOS without firmware (`-f kcboot`): `mkkc.py` wraps it as a kernel collection, and
the `handover-*` checks read what is there the way XNU does: boot_args, the EFI memory map, the device tree with the
machine's ID, the ACPI and SMBIOS tables, a disk in memory, the empty settings store, and that all memory marked free
is zero, which `uvm-fresh-memory` promises.

`ring3-instructions` (last, always on) checks that a program in ring 3 cannot end the VM with one instruction, since
jobs from strangers run in these VMs. It maps a code and a stack page for ring 3, enters it with `iretq` once per
instruction and prints a `ring3` line with what came back: `vmcall`, `cpuid`, `rdmsr`, `wrmsr`, `in`, `out`, `hlt`,
`monitor`, `mwait`, `xsetbv`, `invd`, `wbinvd`, the VMX instructions, `getsec`, `rdpmc`, `rdtsc`, `rdtscp` and `int3`.
Each must give what the CPU gives outside a VM (`#GP(0)` or `#UD`, `#BP` for `int3`, nothing for `cpuid`, `rdtsc` and
`rdtscp`), with CR4.TSD and CR4.PCE clear (so `rdtsc` runs and `rdpmc` faults) and CR4.OSXSAVE set where the CPU has
XSAVE (so `xsetbv` gives `#GP`, not `#UD`). Two exceptions: `vmcall` always goes to the hypervisor, which may answer
`#UD` or `#GP`, and `rdtscp` may give `#UD` where CPUID hides it. If the VM ends on one, `testkernel.sh` names it.
Under KVM, KVM answers `vmcall` itself (`#GP(0)` from `kvm_amd` under `local-kvm.sh`; KVM's hypercall code puts -1 in
rax for ring 3, which the check also takes) and never passes it or the VMX instructions to uvm-vmm, so a KVM run
checks the test and the port, not the macOS path, where Hypervisor.framework hands every `vmcall` and VMX instruction
from any ring to uvm-vmm. That needs a run of the same kernel on a Mac with the macOS uvm-vmm-core (`-b uvm`; `-d` is
the `kcboot` start, not a Mac switch, and the kernel has to be built on Linux, since the script calls GNU `ld` and
`objcopy`).

If the VMM stops the guest, the last `run` or `form` line names what it was at.
CI runs it on QEMU with KVM as well, to tell a wrong check from a wrong VMM.

## Linux guest

    vmm/kvm/linuxguest.sh [-b qemu|uvm] [-c cpus] [-m megabytes] [-n tap] [-a checks] [-k 'kernel arguments']

Boots Ubuntu's kernel (downloaded by `fetch-kernel.sh`, never part of this
repository) with an initramfs of busybox and `linuxguest/`: virtio-blk and AHCI read, written and compared on
both sides, TCP over the network card, vsock in both directions and under load, published ports (`-p`, through our agent,
which is in the initramfs: a client from before the start, echo, round trips, a port where nothing listens), shared folders (`virtio-fs`, one to write and the same one read-only: a tree compared on both sides,
renamed, linked and removed files, four files written, read, mapped and cut at random for 5 s, a change by the host), disk and folder speed (printed, not
judged), virtio-console, virtio-rng, serial output and input, every clocksource against the TSC, timers on
each CPU, `/proc/interrupts` and the kernel's log. Then a second start that ends in a reboot. Same
`ok`/`FAIL`/`DONE` lines; `problem:` lines at the end say what the host side found.

Under QEMU vsock runs over the guest's own loopback only, no ports are published and no folder is shared. `-a cpus,ahci` runs
those checks alone. `-n tap0` gives uvm-vmm a network card (needs root or sudo
once). Needs `busybox-static`, `cpio`, `kmod`, `zstd` and a static libc.

On a slow machine `UVM_LESS=40` sends less. In `local-kvm.sh`, keep the output folder in the VM's memory, since
files that grow while others read them lose pieces over 9p:

    vmm/kvm/local-kvm.sh -c 2 -m 3500 -t 590 env UVM_LESS=40 UVM_AGENT=AGENT vmm/kvm/linuxguest.sh -b uvm -c 1 -m 512 \
        -t 500 -k uvm.patience=100 -a vsock-from-host,ports-early,ports,ports-load -o /dev/shm/lg

`UVM_AGENT` is `vmm/guest/build/agent-linux`, built with `CFLAGS="-Os -static"`, to save building it in there.

## Load

    vmm/kvm/load.py [-b qemu|uvm] [-n starts] [-j at once] [-c cpus] [-m megabytes] [-T tap] load|starts|stop [HOW]...

Boots the same kernel with one program of ours (`loadguest/load.c`) and every device at once: five virtio and four
AHCI disks, network card, vsock, virtio-console, virtio-rng. `load` works all of them together for 15 s, with 300
connections each over TCP and vsock in both directions; `starts` does a little of it and is for `-n 200`; `stop` ends
the VM while 36 writers are busy, by SIGKILL, by SIGQUIT, or by the guest's kernel (power off, restart, restart
without shutting anything down).

Every sector says which disk, place and write it is from, and the guest names each write that a flush has followed.
Afterwards the images are read on the host: all those writes must be there, and nothing in a place where it was not
written. QEMU (`-b qemu`) has no vsock here and gets one connection at a time from the host.

In `local-kvm.sh`, build first by running it once outside with the same `-o`, and make it small:

    vmm/kvm/local-kvm.sh -c 2 -m 3500 -t 110 vmm/kvm/load.py -o FOLDER -c 1 -m 512 -s many=3 -s short=2 \
        -s bytes=3000 -s console=300 -s limit=70 starts

`tests/test_disks.c` and `tests/test_vsock.c` in `vmm/hv` put the same kind of load on the devices without a VM.

## Firmware and our own XNU

    vmm/kvm/starts.py [-n starts] [-j at once] [-c cpus] [-v] FILE.fd
    vmm/kvm/starts.py [-n starts] [-c cpus] [-m megabytes] [-v] -r INIT FILE.kc

The second form starts a kernel without firmware (`-f kcboot`). `vmm/kernel/linux` builds one from Apple's public
source, with a small process 1 of ours that becomes a disk in memory (`UVM_VMM_RAMDISK`), and
`boot/mkcollection.py` makes the `.kc`. The kernel stays on the machine that built it, and Apple's own kernels stay on
Macs. XNU halts before its first output on a processor that no Mac had, AMD's and newer Xeons, so the
script sets `UVM_KVM_INTEL=1`, which shows the guest an Intel Penryn.

`QUIT` makes uvm-vmm print each CPU's state, the interrupts it was given and its last 48 accesses before it stops.
