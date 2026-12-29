# vmm/: our own fast-boot VMM work

Goal (the owner, 2026-12-23): cold boot a purpose-built, trimmed macOS guest in about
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
  PAUSE/RESUME (hyperkit's vCPU pause, SIGUSR1/SIGUSR2; PAUSE answers OK only once every vCPU waits or sleeps and the disks' requests are written and flushed, `UVM_VMM_PAUSED=FILE` in the core), AGENT (guest vsock
  port 7070 through hyperkit's virtio-sock). `UVM_VMM_TIMEOUT=SECONDS` makes
  the core power itself off. Never SIGKILL the core: a vCPU inside
  `hv_vcpu_run` may keep the process alive.
- `vzefi/`: a small VZ EFI runner with the private SPI listed below.
- `firmware/`: builds edk2 pieces on Linux: Virtio10, VirtioSerialDxe (stock and
  patched), TerminalDxe, OVMF, bhyve UEFI; `serialtest.efi` writes a marker to
  every serial port.
- `tools/`: `vmxcap` (VMX capabilities and VM exit cost), `smc-osk` (reads the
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

## edk2 issue 10576 (the owner's): VirtioSerialDxe on VZ — fixed

Symptom: with VZ's virtio console, the driver sends but nothing arrives. Test
(`ci/vz-serial.sh`): VZ's own EFI on an Intel runner, UEFI shell, load the
drivers, write a marker to every serial port, read the host's console file.

What the runs showed (2026-12-23):
- VZ's EFI on Intel is EDK II and already has edk2's virtio transport (6
  VIRTIO_DEVICE handles); it has no serial driver.
- VZ's console device offers only VIRTIO_F_VERSION_1, not MULTIPORT.
- Stock driver: a serial port appears and writes "succeed", but the host file
  gets 0 bytes (the owner's bug, reproduced).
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

Nothing was posted to edk2: the owner's rule is to push only to our own repos.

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

### Direct kernel boot: `-f kcboot` (2026-12-24 10:00Z)

uvm-vmm starts macOS's kernel collection itself, with no firmware, OpenCore or boot.efi
(`vmm/hv/src/lib/firmware/kcboot.c`). This is now the main route; the firmware path is the fallback (`vmm/firmware/README.md`, "The fallback").

The base disk is HFS+ by default (kboot 071, two Macs, interleaved, from the command to the first command:
4.04 s against 5.77 s on a fast Mac and 4.88 s against 6.98 s on a slow one, 16 of 16 starts good, with the static
process 1 and PAGE_CHUNK): `vmm/ci/mkbase.sh DIR` makes DIR/disk.img with its boot.kc and boot-uuid (media=UUID)
from this Mac's recovery image in about 1 minute (vmm/hostbase), `ROOTFS=apfs` the older APFS disk.cdr with
mkrecovery.sh (about 4 minutes; `PID1=uvm-init` keeps uvm-init as process 1). direct-boot.sh finds an HFS+ base's
files beside its disk.img and falls back to taking them from an APFS image's Preboot volume.

macOS 10.8 to 10.15 take the same route. Apple's recovery images of them are HFS+ with the kernel in the system folder, which
mkbase.sh makes a base from too. They have neither virtio nor vsock drivers, so such a start uses AHCI disks and an e1000 card,
and the agent's connections go over a small shared disk (`vmm/guest/agent_line.c`). `uvm-start` puts the sockets of vsock in
front of it (`vmm/tools/uvm-line.h`: `VMDIR/vsock/connect` and the ready line), so whoever uses it sees no difference, but for
published ports and shared folders, which those versions can't have. direct-boot.sh leaves the disk to `ci/uvmctl.py`.

Off switches for what has no setting otherwise, today's behaviour staying the default: UVM_VMM_VMNET_WAIT=1 (wait for
vmnet before the VM starts), UVM_VMM_AHCI_ROTATING=1 (AHCI disks say they turn), UVM_VMM_TIMER_SIGNAL=always (wake
the timer thread for every reset), UVM_VMM_MEM_UNALIGNED=1 (guest memory not lined up to 2 MB in the host),
UVM_VMM_IOAPIC_ALWAYS=1 (stop all processors for masked IOAPIC entries too), UVM_VMM_SMC_LATE=1 (read the host's
SMC keys at the guest's first ask), UVM_VMM_LATE_CPUS=1 (create processors when the guest starts them),
FB=1 in direct-boot.sh (a framebuffer). UVM_VMM_CFG_MEM=1 maps bus 0's config space read-only into the guest.

One command, from an HFS+ base (`disk.img`), Apple's recovery image as downloaded (`BaseSystem.dmg`) or an APFS image (`.cdr`):

    vmm/ci/direct-boot.sh IMAGE VMDIR      # starts the VM in the background
    vmm/ci/direct-boot.sh --stop VMDIR     # powers it off

`vmm/ci/uvm-start IMAGE VMDIR` (built from vmm/tools/uvm-start.c) does the same in one process for a prepared VM
(30 ms against 127 ms for the script on a slow runner, session 079) and hands everything else to direct-boot.sh. It is
the interface for the uvm tool: it finds uvm-vmm-core beside itself, takes `DISKS=PATH[:ro],...` (attached in order
after the base), `SERIAL=PATH`, and with `EVENTS_FD=N` stays the VMM's parent, writes `started` and `exited` JSON
lines to that descriptor and exits 0 (powered off), 2 (bad arguments or files), 10 (reset), 11 (triple fault),
12 (VMM error), 13 (VMM not run), 14 (forced power off) or 128+N (signal N). SIGTERM presses the ACPI power button,
which macOS recovery ignores (session 082), so a graceful stop goes through the agent; SIGQUIT powers off. The full list is at the top of uvm-start.c.

It converts a `.dmg` to a raw disk once, takes the kernel collection and boot UUID from the image's
Preboot volume, makes the VM's own `system-id` once (kept in VMDIR, so a VM keeps its platform UUID and
no two VMs share one), refuses to start while another VM runs on the Mac, and runs

    uvm-vmm-core ... -s 3,ahci-hd,DISK -s 7,virtio-sock,guest_cid=3,path=VMDIR/vsock \
        -f kcboot,VMDIR/boot.kc,BOOT_UUID,BOOT_ARGS       (UVM_VMM_SYSTEM_ID, UVM_VMM_SMC=1)

`-p 8080:80` beside these publishes a TCP port of the guest on the host, without a network card (`hv/README.md`).

Env: CPUS, MEM, BOOT_ARGS (default serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1, the kernel
thread's set, and only serial=0 with one CPU; serial=3 for a serial console), FRESH_MEMORY (default 1: the loader takes pmap_init's zeroing of
memory that is zero already out of the loaded kernel; direct boot only, the firmware path panics with it), TRIM (default 1: the loader shortens
the kernel's driver list and leaves out the USB, Bluetooth and Thunderbolt drivers; TRIM=0 keeps them, which USB
passthrough would need; the kernel thread measured 6.96 s against 8.32 s on three Macs), NET=1, VSOCK, NETKEY, DISKDEV (virtio-blk by
default since kboot 052: it boots cleanly and was about 0.9 s faster than AHCI; ahci-hd still works), FOREGROUND=1.
`vmm/ci/vm-up.sh KCBOOT=1` does the same inside the CI scripts.

`UVM_VMM_NVRAM=NAME=VALUE` shows macOS one variable of Apple's in its otherwise empty NVRAM, for example
`prev-lang:kbd=en-US:0`, the language that recovery then doesn't ask for (that it doesn't is still to be seen).

`UVM_VMM_FIXED_ADDRESSES=1` takes the random part out of programs' addresses, by writing 0 where the loaded copy of the kernel draws a number for them (10.7.5 to 10.15.7, one to four places), and adds `-disable_aslr`, which the loader of
macOS up to 10.15 reads for the shared libraries, once System Integrity Protection's flags say that this is one of Apple's own installations (0x10, which the option
sets too). It's for Intel guests on ARM processors, whose translations then serve the next start too. It weakens a
protection inside the VM, so it's off by default and `UVM_VMM_SECURE=1` keeps it off.

`UVM_VMM_FIXED_ADDRESSES=start` weakens it less: programs keep addresses that nobody can foresee, but the kernel draws them once for each start of the VM and not for
each process. A number, like `0x5c71`, stands for the same draw at each start with it, for translations that are kept between starts. Only Intel guests on ARM gain from either.

While no `opendirectoryd` has registered, the kernel sleeps half a second each time a user other than root looks up a path whose rights hang on a group, and then goes on
without an answer. The loaded copy goes on at once (`no_wait_for_groups`). `UVM_VMM_GROUPS_WAIT=1` leaves the sleep in.

`UVM_VMM_ACPI_PLUGIN=1` gives the first processor's ACPI object the property `plugin-type` = 1. Then `X86PlatformPlugin` should take the
processors and not `ACPI_SMC_PlatformPlugin`, which waits 5 s for a driver that a VM never gets (10.15.7 with all its drivers). The table is
checked with ACPICA's tools, and 10.15.7 doesn't wait any more with it. Off by default, as no other macOS has started with it yet.

What the loader hands over: the collection's segments at `vmaddr - 0xffffff8000000000` (no slide), with
the kexts' chained fixups left to the kernel (`KC_hdrs_vaddr`); boot_args; a device tree like boot.efi's
(/chosen, /efi, /efi/platform with `system-id`); an EFI memory map; a GDT; an EFI system table whose
runtime services act as an empty NVRAM (GetVariable and GetNextVariableName find nothing, SetVariable
drops the value, QueryVariableInfo gives sizes, the rest return EFI_UNSUPPORTED); uvm-vmm's ACPI and
SMBIOS tables. Entry at the collection's LC_UNIXTHREAD address, 32-bit protected mode, paging off.

Why `system-id` and the NVRAM: Apple's kernel (not the public source) waits in
`bootstrapPublishPlatformData`, run from the boot-only segments' static destructor in
`OSKextRemoveKextBootstrap`, for the IOPlatformUUID resource. On Intel that is published only once an
NVRAM controller registers (AppleEFINVRAM, which needs the EFI variable services) and is built from
/efi/platform `system-id`. Found with a thread dump of guest memory (below).

Times (kboot 044, one Mac, 4 GB, 4 CPUs, guest-init's agent as process 1, dyld unpacked, serial=0):
first command 9.2 to 13.4 s from VM start, average 11.4 s over five boots, against 22.6 and 26.7 s
through firmware with the same image. Apple's own recovery image boots straight to launchd's services.
With the KVM thread's second batch (kboot 047, same Mac): 8.2 to 9.7 s, average 8.95 s. Later Macs ran
slower (9.6 to 17 s) and slow down as a session goes on; GitHub's Intel Macs have been lost after 11 to 17 VM
starts, so a session stays near eight.
With the kernel thread's boot arguments and FRESH_MEMORY (kboot 061, one Mac, virtio-blk, interleaved):
2 GB 5.48 s, 4 GB 6.04 and 6.38 s, 8 GB 6.21 and 6.54 s, against 7.80 and 8.25 s for 4 GB without them.
Memory size now costs about 0.3 s per doubling instead of about 3 s; these are direct-boot.sh's defaults.
On a slow Mac (kboot 063) the same defaults gave 8.9 to 10.5 s, and direct-boot.sh itself 8.65 s from the command
with the collection cached. With the shorter driver list too (kboot 069): 5.7 to 7.2 s, and 5.43 s with the
process-1 thread's static process 1 (PID1=uvm, not a default yet). Boot flags 0x49 and 0x79 measured the same.

The fallback on the same VMM build (BHYVE-min, OpenCore, boot.efi; run 51567430194, one Mac, 4 GB, 4 CPUs,
serial=3): five boots of five got to a command in the serial shell. Kernel's first line after 11.8 to 13.2 s
(median 12.6), shell after 26.4 to 36.2 s (median 28.1).

Debug aids: `UVM_VMM_MEMDUMP=SECONDS,DIR` writes guest memory; `vmm/tools/kthreads.py` lists the kernel's
threads in it with wait events and backtraces (offsets from the KDK's dSYM via `vmm/tools/kdkoffsets.py`);
`UVM_VMM_PEEK=GPA,...`; `vmm/tools/kdkaddr.py`, `kcsym.py`, `kcdis.py`, `kcplist.py` read the collection
and the KDK on the runner. A live session doesn't rebuild uvm-vmm by itself: a script that changes it must
run `make -C vmm/hv`.

## What CI can't do

Hosted runners can't `screencapture` (no screen-recording grant), and this
project's sessions can't download Actions artifacts, so results go into the
job logs: serial logs, milestones, OCR of the screen. The uvm-vmm job also
pushes its logs every 20 s to a `vmm-logs/<run>-<job>` branch
(`ci/beacon.sh`), so a job that times out still leaves them.

CI pitfall found the hard way: a background `tail -f` used to keep the core's
stdin open inherited the step's stderr, so `| tee` never saw end of file and
the step ran until the job timeout. The scripts now use a FIFO.
