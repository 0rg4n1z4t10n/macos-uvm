# vmm/: our own fast-boot VMM work

Goal (Pedro, 2026-12-23): cold boot a purpose-built, trimmed macOS guest in about
3 seconds, on Intel and Apple silicon, using Hypervisor.framework and/or
Virtualization.framework, private APIs allowed. Experiments run on GitHub's Intel
macOS runners (`macos-15-intel`), which give jobs nested VT-x. Workflow:
[`.github/workflows/vmm.yml`](../.github/workflows/vmm.yml).

## Three ways to run x86_64 macOS on an Intel Mac, all tried here

| Path | What it is | Status |
|---|---|---|
| **VZ EFI** (`vzefi/`) | Apple's own VMM (Virtualization.framework) with its EFI boot loader, booting OpenCore, then macOS. Private SPI: custom EFI ROM, VNC server, GDB stub, pvpanic. | VZ's EFI on Intel is EDK II with virtio built in; the UEFI shell boots in under a second. OpenCore → Apple's boot.efi loads the kernel collection and calls ExitBootServices; then VZ stops the VM ("internal virtualization error"). Cause (from VZ's own unredacted log, SIP is off on the runner): VZ's x86 instruction emulator for device memory is minimal. XNU's `bt $16,(%rax)` on MMIO hits `FIXME: "Two bytes opcode 0xba"`; patching it to `testb $1,2(%rax)` hits `FIXME: "Opcode 0xf6"`. VZ on Intel only emulates plain moves, so a macOS guest would need every MMIO access in the kernel and kexts rewritten. Parked in favour of uvm-vmm. |
| **uvm-vmm** (`hv/`, `launcher/`) | Our VMM: hyperkit (xhyve, bhyve) core on Hypervisor.framework, plus what macOS needs (bhyve framebuffer for GOP, VMM TSC leaf), bhyve UEFI, OpenCore. | Boots macOS 15 recoveryOS to its graphical screen on the runner (4 vCPUs, 4 GiB, logging mostly off, run 51384709610): kernel 21 s, launchd 36 s, WindowServer 80 s, Recovery screen ~132 s. Firmware to OpenCore ~10 s and boot.efi ~11 s are the next targets. |
| **QEMU** (baseline) | QEMU with `-accel hvf`, OSX-KVM's OVMF and OpenCore. | Boots macOS 15 recoveryOS to the Recovery app: kernel at ~20 s, app at ~140 s (nested virtualization on the runner). QEMU from MacPorts (Homebrew has no Intel bottles). |

Why OpenCore: on Intel, the firmware is ours, so boot-args, kernel caches, kext
injection and skipping boot stages are all possible (Apple silicon guests allow
none of that). `ci/mkopencore.py` makes a config that boots at once (no picker,
no timeout), loads only Lilu + VirtualSMC (so no SMC device is needed in the
VMM), and logs verbose kernel output to the serial port.

## Pieces

- `hv/`: uvm-vmm-core, from [hyperkit](https://github.com/moby/hyperkit) (BSD).
  Added: `pci_fbuf.c` (bhyve's framebuffer, mapped into the guest with
  `hv_vm_map`; `dump=DIR` writes the screen every 5 s and logs each picture
  change), CPUID leaf 0x40000010 (TSC and APIC bus kHz, which XNU reads under a
  hypervisor), instruction fetch from the boot ROM for MMIO emulation, a
  BAR-mapping hook, `applesmc.c` (Apple SMC; OSK keys read from the host's SMC
  at run time; declared in ACPI only with `UVM_VMM_SMC=1`), an SSDT with one
  ACPI Processor per vCPU, and instruction emulation for the ALU/TEST forms and
  128-bit SSE moves on device memory.
  Fixed for macOS guests: VMX controls seeded from a stray read (vCPU stuck at
  the reset vector), LAPIC version 0x14, INIT/SIPI from any CPU and
  lowest-priority delivery, PCI INTx routed to the GSI hyperkit's DSDT names
  (it was off by one, so the second AHCI disk never got its interrupts), MSI
  address/data refreshed after enable, BARs that stay decoded across firmware
  moves, SMBIOS memory sizes in MiB. Debug aids: per-vCPU exit, vector, MMIO
  and I/O histograms, IOAPIC and AHCI state (`UVM_VMM_TRACE=SECONDS`).
  boot.efi still needs OpenCore's CustomMemory: with SMBIOS memory alone XNU
  panics in PHYSMAP_PTOV.
- `launcher/`: `uvm-vmm`, the uvm backend front end:
  `uvm-vmm run --bundle DIR --control SOCKET`, and `uvm-vmm features`. Bundle:
  `config.json` (arch amd64), `disk.img`, optionally `firmware/fw.fd` and
  `firmware/opencore.img`; otherwise it uses the installed
  `firmware/BHYVE.fd` and clones the installed `opencore.img` (made by
  `ci/mkopencore.py --memory-template`), writing the VM's memory size over the
  placeholders. `ci/backend-test.sh` drives it the way uvm does.
  Control: STATUS, STOP (ACPI power button), KILL (hard power-off: SIGQUIT to
  the core, which suspends the VM and kicks every vCPU out of `hv_vcpu_run`),
  PAUSE/RESUME (hyperkit's vCPU pause, SIGUSR1/SIGUSR2), AGENT (guest vsock
  port 7070 through hyperkit's virtio-sock). `UVM_VMM_TIMEOUT=SECONDS` makes
  the core power itself off. Never SIGKILL the core: a vCPU inside
  `hv_vcpu_run` may keep the process alive.
- `vzefi/`: a small VZ EFI runner with the private SPI listed below.
- `firmware/`: builds edk2 pieces on Linux: Virtio10, VirtioSerialDxe (stock and
  patched), TerminalDxe, OVMF, bhyve UEFI; `serialtest.efi` writes a marker to
  every serial port.
- `tools/`: `vmxcap` (VMX capabilities and VM exit cost), `hvbench` (cost of a
  first touch of guest RAM for each way to back it, of a VM exit, of a VMCS
  access and of `hv_vcpu_interrupt`, with both run calls), `smc-osk` (reads the
  host SMC's OSK keys at run time, so neither repo nor logs hold them), `ocr`
  (Vision OCR of VM screens into CI logs).
- `ci/`: the experiment scripts the workflow runs.

## Private Virtualization.framework SPI on Intel

Found by reading [Code-Hex/vz](https://github.com/Code-Hex/vz)'s generated
bindings for amd64 (read only). Useful ones:

- `-[VZEFIBootLoader _setROMImageURL:]`: our own EFI ROM.
- `_VZBinaryBootLoader` / `_VZBinaryBootLoaderSegment`: load raw images at
  addresses and jump to an entry point (own firmware or direct kernel boot).
- `_VZLinearFramebufferGraphicsDeviceConfiguration`: a plain framebuffer.
- `_VZVNCServer` (+ `_VZVNCNoSecuritySecurityConfiguration`): headless screen.
  It aborts the VM if a client doesn't offer DesktopSize/ExtendedDesktopSize.
- `_VZGDBDebugStubConfiguration` (`-[VZVirtualMachineConfiguration _setDebugStub:]`).
  On the Intel runner (macOS 15) VZ fails to start with it: VZ's VM process
  dies with an illegal instruction.
- `_VZPvPanicDeviceConfiguration`, `_VZTemporaryRAMStorageDeviceAttachment`,
  `_VZCustomMMIODeviceConfiguration`, `_VZPCIPassthroughDeviceConfiguration`,
  `_VZSocketSerialPortAttachment`.

## edk2 issue 10576 (Pedro's): VirtioSerialDxe on VZ — fixed

Symptom: with VZ's virtio console, the driver sends but nothing arrives. Test
(`ci/vz-serial.sh`): VZ's own EFI on an Intel runner, UEFI shell, load the
drivers, write a marker to every serial port, read the host's console file.

What the runs showed (2026-12-23):
- VZ's EFI on Intel is EDK II and already has edk2's virtio transport (6
  VIRTIO_DEVICE handles); it has no serial driver.
- VZ's console device offers only VIRTIO_F_VERSION_1, not MULTIPORT.
- Stock driver: a serial port appears and writes "succeed", but the host file
  gets 0 bytes (Pedro's bug, reproduced).
- Cause: the driver enables each port's virtqueues when the device announces
  the port, after DRIVER_OK. VZ ignores queues enabled after DRIVER_OK (virtio
  1.0 3.1.1 puts queue setup before DRIVER_OK; Linux's virtio_console sets up
  every port's queues at probe time, which is why Linux works).
- A first patch that skipped the control queues when MULTIPORT isn't offered
  hung. That was not VZ needing the control handshake: the patch still left
  the 10 ms timer reading the control ring it had never set up. Fork commit
  c2 (below) skips the control queues and the timer without MULTIPORT, and
  works on VZ.

First fix (2026-12-23 morning): one patch that set up every port's queues
before DRIVER_OK and kept the control handshake. Replaced by the reviewed
series below.

Nothing was posted to edk2: Pedro's rule is to push only to our own repos.

PR-ready version on our fork 0rg4n1z4t10n/edk2, branch
virtio-serial-queues-before-driver-ok, tested by the `vz-serial` job
(variants in `ci/edk2-variants`, built by `firmware/build-variants.sh`;
the host side of the console now gets a line a second and serialtest reads
it back). Run 51347896033, 2026-12-23:

| Variant | Host got | Guest read from host |
|---|---|---|
| stock b37246c | 0 bytes | 0 bytes |
| c1 2f11c40 (queues before DRIVER_OK, control queues kept) | 106 bytes: TerminalDxe's escapes + 2 markers | 120 + 64 bytes, `UVM-HOST-IN-01`… |
| c2 a8850f9 (c1 + no control queues without MULTIPORT, port 0 is a console) | same | same |
| c2 DEBUG | same; debug log on screen: "features ok: v1.0", port 0 UART created | 120 + 80 bytes |

Reviewed series, fork commit bccf78f (6 commits on b37246c), run 51356269513:
stock again 0 bytes both ways; bccf78f RELEASE and DEBUG: host got 106 bytes
(escapes + both markers), guest read 120 + 80 (RELEASE) and 120 + 64 (DEBUG)
bytes of `UVM-HOST-IN-…`, no hang ("features ok: v1.0", port 0 UART).
`firmware/patches/` now holds its first four commits (the fifth only changes
a log message elsewhere, the sixth adds a host unit test); they apply in
order to the edk2 commit `build-edk2.sh` pins.

## Recovery as the runner's base (in progress)

Apple's recoveryOS (BaseSystem) is a small, unsealed macOS: 1.1 GB, with sh,
bash, perl, curl, tar and ssh, but no zsh, python3, git, make or compilers.
`recovery/` turns it into a boot disk that starts our own program instead of
the Recovery app. Apple's files are never stored here: the disk is made on
the runner from its own recovery volume, or from Apple's recovery service.

- `recovery/mkrecovery.sh SRC.cdr OUT.cdr FACTS.txt` copies the whole raw
  recovery disk (its APFS container has the system volume and a Preboot
  volume, and boot.efi reads the kernel collection from Preboot, so a freshly
  made volume can't boot), mounts the system volume read-write, takes
  WindowServer and the Recovery, installer and language apps out of launchd
  (both its job cache `System/Library/xpc/launchd.plist` and the plists, through
  `launchd-edit.py`), and adds `/usr/local/uvm/init.sh` as a launchd job whose
  output goes to the console (the serial port with `serial=3`). FACTS.txt
  lists the volumes, sizes, tools and every launchd job. Needs sudo.
- With `EARLY=1` (vm-up.sh's default) init also starts from `rc.cdrom.sh`, the
  last of recovery's boot scripts (its template is on the image), about 20 s
  before launchd would start it: launchd first runs its boot tasks (mounting
  the VM volume, building the RAM data volume from a template, recovery's
  scripts) and then starts ~27 always-on daemons one at a time, stalling while
  it flushes its log to the serial console.
- `init.sh` waits up to 20 s for a data volume under `/Volumes` (one with
  `uvm-session`, `uvm-run.sh` or `actions-runner/`). With `uvm-session` it
  starts the serial shell (`shell.sh`); otherwise it reports the system and
  runs `uvm-run.sh` from each volume, then powers the VM off.
- `shell.sh` takes commands and files on the serial console and answers on
  it, so it needs no network. `ci/vmsh.py` is its host side.

### Live session: one Intel runner, many experiments

A push that changes `vmm/ci/live-start` (`first=NNN`) starts the `live` job of
`vmm.yml` and nothing else. It runs `vmm/live/NNN.sh`, then NNN+1 and so on
as they are pushed (pushes under `vmm/live/` start no new run), with the
working directory `$OUT` (`out/`), and pushes `$OUT/log/` (each script's
output is `log/NNN.log`) to branch `vmm-logs/<run>-live` every few seconds.
It ends 20 minutes after the last script finished, on a script that is just
`stop`, or after 5 hours. Only accounts that can push to this repo can run
anything, and nothing listens beyond the runner (the VM's network is vmnet's
host-only NAT).

In a live script:

    "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh"          # make the disks once, boot, wait for the shell
    vmsh=$GITHUB_WORKSPACE/vmm/ci/vmsh.py
    $vmsh 'sw_vers; mount'                       # runs with bash in the VM as root, exits with its code
    $vmsh -t 1800 - < script.sh                  # a whole script, 30 min limit
    $vmsh --put local.pkg /Volumes/uvmdata/x.pkg # copy a file in (about 1 MB a minute)
    "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"        # power off; vm-up.sh again reboots

`vm-up.sh` keeps its state in `$OUT/vm` (serial.log, vmm.err, the disks) and
takes CPUS, MEM, FWNAME (BHYVE or BHYVE-min), NET=1 (virtio-net on vmnet, VMM
as root), DATA_SIZE, BOOT_ARGS, OC_FLAGS and REBUILD=1. The boot disk is AHCI
slot 3; the data disk (`uvmdata`, writable, 8 GB by default, holds
`uvm-session`) is slot 5 and is where work files go. Recovery's own volume has
about 125 MB free.

To use it from another branch, check out this branch's commit into a folder
and call the same scripts from there, with FW and OSXKVM set as in the
`live` job.

`ci/recovery-run.sh` is the one-shot version used by the `uvm-vmm` job.

### Boot time work: where each piece stands (2026-12-24 01:40Z)

Live session 4 is run 51470727310; its logs are on branch `vmm-logs/51470727310-live`
(scripts `vmm/live/025.sh` to `035.sh`). Times are from VMM start on the host clock,
one Intel runner, single boots unless noted.

- **Process 1 instead of launchd** (`PID1=1` for `mkrecovery.sh` / `vm-up.sh`,
  `recovery/pid1.sh` installed as `/sbin/launchd`, Apple's moved to `/sbin/launchd.apple`):
  boots and answers. Shell ready at 35.0 s, 8 s after the kernel starts, first command in
  1 s, 13 processes (028.log). Launchd with only our job (`DISABLE=.`): 47.3 s; the image
  with recovery's services: 47.7 s. Repeats (three each, interleaved) are in 033.sh.
  `kill -USR1 1` hands process 1 to Apple's launchd (pid1.sh `to_launchd`); untested
  until 033 runs.
- **Where the 35 s go** (028.log): 9 s before the firmware's first output, 10 s OpenCore and
  boot.efi, 9 s kernel to `load_init_program`, 5 s to pid1.sh's first line, 2 s for its
  RAM volume.
- **virtio-net MAC**: macOS reads virtio config at offset 24 once the device has an MSI-X
  capability; uvm-vmm moves it there only when MSI-X is enabled (as the legacy spec and
  Linux expect). `-W` (MSI, no MSI-X capability) gives the guest its real MAC: DHCP and
  ping to the host work (027.log). Name lookups don't yet (curl can't resolve github.com).
  `vm-up.sh` takes `VMM_FLAGS=-W`.
- **virtio-blk disks** (`RECDEV`/`OCDEV`/`DATADEV=virtio-blk`): the kernel banner comes
  1.5 to 3 s sooner (029.log), but AppleVirtIO's block driver then panics with a divide
  error; that run had no `-W`, so the same layout bug is the likely cause. 032.sh retries
  with `-W`.
- **No framebuffer** (`FB=0`): boots; shell 50 s vs 56 s with it, one boot each (027.log).
  OpenCore without its log (`OC_LOG=`): no change (029.log).
- **vsock**: recovery's AppleVirtIO attaches `AppleVirtIOSocket` to uvm-vmm's virtio-sock
  (`VSOCK=1`, device on slot 7, host socket `VMDIR/vsock/connect`). `recovery/vsockd.pl`
  (started by init.sh, port 1024; first line = command, rest = its stdin, one 0x06 byte
  acknowledges) listens in the guest, but the host's connection (`ci/vsock.py`) gets no
  answer (030.log). `UVM_VMM_VSOCK_DEBUG=1` logs the device's protocol to vmm.err; 035.sh
  tries both directions with it.
- **`-w` is hyperkit's "ignore unknown MSRs"**, not memory wiring (`vm-up.sh` switch
  `IGNORE_MSRS`, default on). Without it the kernel never started (031.log, `nowire-a`).
- **Serial shell**: `shell.sh` timeouts now kill the command's process tree by PID
  (recovery has no sysmond, so pkill can't work).
- **Timed trials**: `ci/trial.sh TAG VAR=VALUE...` boots once and prints a row with the
  first firmware output, kernel banner, process 1, init, shell and first vsock answer.
- **Direct kernel entry** (this thread): `UVM_VMM_KDUMP=DIR` captures registers and guest
  memory when the kernel switches itself to 64-bit mode right after boot.efi's hand-over;
  `UVM_VMM_KLOAD=DIR` starts a VM from that capture; `tools/kentry.py DIR` prints boot_args,
  the EFI memory map and the device tree. The capture holds Apple's code and stays on the
  runner. XNU (`osfmk/i386/i386_init.c`) slides the kext collection itself, so a loader
  only has to place it, fill boot_args and a device tree, and enter `_start` in 32-bit
  protected mode with paging off and boot_args in eax.

### Speed switches

Environment variables of `uvm-vmm-core`, for comparing on one build. The
400 MB test is the guest's first use of that much memory, one run each on one hosted Mac
(run 51527792768): 40.5 s with none of the switches, under 1 s the second time.

| Variable | Effect |
|---|---|
| `UVM_VMM_TIMELINE=1` | `uvm-time: <ms> <event>` lines on stderr, counted from `UVM_T0` or the process start: the core's own steps and the firmware's marks (port 0xB1D4, value 0xB1D8). After each, and every 250 ms, vCPU 0's exits by reason, its time in the guest, in our handlers and halted, and the busiest ports, MMIO pages and 16 MB regions of RAM with EPT violations. |
| `UVM_VMM_RUN_UNTIL=1` | `hv_vcpu_run_until(FOREVER)` instead of `hv_vcpu_run`. The old call comes back for every EPT violation in mapped RAM, although the kernel has resolved it (SDK header). 400 MB: 33.1 s. Off by default: several hosted Macs went silent during VMs with it; whether it is the cause is not known. |
| `UVM_VMM_MEM=prefault` | Background threads (`UVM_VMM_MEM_THREADS`, 2) touch guest RAM: the first 512 MB, the last 512 MB below 3 GB, RAM above 4 GB, then the rest, up to `UVM_VMM_MEM_MB` (0: all). 400 MB: 34.4 s with `RUN_UNTIL`, so no gain, and it takes the whole of the guest's RAM from the host. |
| `UVM_VMM_MEM=superpage` | 2 MB host pages for `UVM_VMM_MEM_MB` (1024), half from the start of RAM and half from its end; allocated before the VM starts. Falls back to plain memory with a message. Don't use it on a hosted Mac: the Mac went silent at both starts with it so far. |
| `UVM_VMM_MEM=warm` | Extra vCPUs (`UVM_VMM_MEM_THREADS`, 3) map up to `UVM_VMM_MEM_MB` (1024; 0: all) of guest RAM during the boot by OR-ing 0 into each page. Not run on a Mac yet. |
| `UVM_VMM_VMCS_FULL=1` | Reads the VMCS about as often as before (12 fields per I/O exit); without it, an I/O exit reads 4 and a RAM fault 5. |
| `UVM_VMM_FASTBLK=0` | Hides the firmware's fast disk port (0xB1D0, `lib/uvm_fastblk.c`), which is otherwise always there. |

`-w` only makes unknown MSRs harmless; it wires no memory.

### Which firmware

Seconds from the VMM's start on one hosted Mac, the three taking turns, `hv_vcpu_run`, 4 GB,
OpenCore path: median (range), run 51540482054.

| Firmware | Boots | Kernel's first line | Serial shell |
|---|---|---|---|
| BHYVE | 5 | 17.4 (16.4 to 22.4) | 32.6 (30.5 on; one had no shell when its wait ended) |
| BHYVE-min | 6 | 10.9 (10.0 to 17.8) | 28.0 (25.1 to 37.4) |
| BHYVE-uvm | 6 | 7.2 (5.8 to 12.4) | 22.4 (20.4 to 33.3) |

BHYVE-min is the fallback for the direct kernel boot. It needs more than 1 GB of RAM.

### Direct kernel boot: `-f kcboot` (2026-12-24 04:10Z)

uvm-vmm can start macOS's kernel collection itself, with no firmware, OpenCore or boot.efi
(`vmm/hv/src/lib/firmware/kcboot.c`):

    uvm-vmm ... -f kcboot,KC,BOOT_UUID[,BOOT_ARGS]

- `KC` is `BootKernelExtensions.kc` from the recovery image's Preboot volume
  (`<uuid>/boot/System/Library/KernelCollections/`), read from the host file system.
- `BOOT_UUID` is the APFS volume UUID of the system to mount as root.
- The loader copies the collection's segments to `vmaddr - 0xffffff8000000000` with no slide,
  leaves the kexts' chained fixups to the kernel (it sets `KC_hdrs_vaddr`), and builds after the
  collection: boot_args, a device tree (/chosen, /efi, /efi/platform like boot.efi's), an EFI memory
  map, a GDT, an EFI system table whose runtime services all return EFI_UNSUPPORTED, and the
  ACPI (0xf2400) and SMBIOS (0xf1000) pointers to uvm-vmm's own tables. It enters `_pstart` in
  32-bit protected mode with paging off and boot_args in eax, as boot.efi does.
- `vmm/ci/vm-up.sh` with `KCBOOT=1` extracts the collection and UUID from the recovery image and
  passes them; it also sets `UVM_VMM_SMC=1` (SMC device in the ACPI tables). Use `-W` (MSI virtio).
  `vmm/ci/trial.sh TAG KCBOOT=1 ...` times one boot.
- Where it stands: kernel banner at 0.8 to 1.1 s from VM start (17 to 24 s on the firmware path),
  ACPI, AHCI, APFS and SMC up by 8 to 10 s, then every processor idles. With the KDK's symbols
  (`vmm/tools/kdkaddr.py`), `max_cpus_initialized` reads 1 and `startup_phase` reads LOCKDOWN, so
  the kernel stops between `kernel_startup_initialize_upto(STARTUP_SUB_LOCKDOWN)` and bsd_init's
  Copyright line. `debug=0x8 startup_debug=1` in BOOT_ARGS prints the kernel's own startup steps.
- Debug aids: `UVM_VMM_PEEK=GPA,...` prints 8 bytes at each guest address every
  `UVM_VMM_TRACE` seconds; `UVM_VMM_KDUMP=DIR` captures boot.efi's hand-over on the firmware path
  and `UVM_VMM_KLOAD=DIR` replays it; `vmm/tools/kentry.py`, `kcload.py`, `kcsym.py` read
  captures and collections.

## What CI can't do

Hosted runners can't `screencapture` (no screen-recording grant), and this
project's sessions can't download Actions artifacts, so results go into the
job logs: serial logs, milestones, OCR of the screen. The uvm-vmm job also
pushes its logs every 20 s to a `vmm-logs/<run>-<job>` branch
(`ci/beacon.sh`), so a job that times out still leaves them.

CI pitfall found the hard way: a background `tail -f` used to keep the core's
stdin open inherited the step's stderr, so `| tee` never saw end of file and
the step ran until the job timeout. The scripts now use a FIFO.
