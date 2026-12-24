# macOS guest versions

Which macOS versions can run as guests of `uvm`, how far each one gets today, and what stops the others.
Everything marked **tested** ran on GitHub's `macos-15-intel` runner through `.github/workflows/compat.yml`; the run is
linked. **Read** means that a source says so and nobody here tried it. **Inferred** is our own conclusion.

<!-- RESULTS -->
## Results

All tested on `macos-15-intel` (Core i7-8700B, macOS 15.8.3 host), guests with 4 CPUs and 4 GB, `uvm-vmm` at 96323d9
and QEMU 11.2.0 with `-accel hvf`. **Menu** means that Apple's recovery system came up to its first screen; the seconds count
from power on to when the check saw it, and Apple's own boot loader takes a good part of them. "Net" means that the guest
got an address by DHCP. A **test disk** is made only from Apple's last combo update for that version. It has the kernel,
most drivers and launchd but no complete system, so it answers whether the version can run here, not whether it can be used.

| Version | Build | uvm-vmm | QEMU |
|---|---|---|---|
| 26 | 26.6.2 (25G83) | menu, 278 s, net | menu, 276 s, net |
| 15 | 15.4.1 (24E263) | menu, 132 s (`vmm.yml`) | menu, 140 s (`vmm.yml`) |
| 14 | Darwin 23.6.0 | menu, 272 s | menu, 240 s |
| 13 | Darwin 22.5.0 | menu, 223 s | menu, 210 s |
| 12 | Darwin 21.6.0 | menu, about 250 s | menu, 210 s |
| 11 | 11.6 (20G165) | menu, 282 s | menu, 195 s |
| 10.15 | 19H2 | menu, 294 s, net | menu, 352 s, net |
| 10.14 | 18G87 | menu, 312 s | menu, 293 s, net |
| 10.13 | 17G65 | menu, 451 s, net | menu, 225 s |
| 10.12 | 16G29 | menu, 231 s, net | menu, 232 s, net |
| 10.11 | 15G31 | menu, 211 s | menu, 184 s, net |
| 10.10 | 14F27 | menu, 202 s, net | menu, 161 s, net |
| 10.9 | 13F34 | menu, 231 s, net | menu, 180 s, net, with a Penryn CPU; stays black with the host's CPU |
| 10.8 | 12F45 | menu, 131 s, net | menu, 112 s, net, with a Penryn CPU; stops at the desktop with the host's CPU |
| 10.7 | 11G63 | menu, 132 s, net | menu, 180 s, net, with a Penryn CPU |
| 10.6 | 10.6.8 test disk | 64-bit kernel, 4 CPUs, drivers, USB keyboard, root disk mounted; its first program not seen yet | kernel (32 and 64-bit), 4 CPUs, drivers, network link; root disk not mounted yet |
| 10.5 | 10.5.8 test disk | not known: the one run, made before the settings below, ended without a result | 32-bit kernel, 4 CPUs, drivers, disk, network link; root disk not mounted yet |
| 10.4 | 10.4.11 test disk | 32-bit kernel, then it stops: Apple's update has no `IOACPIFamily` driver, and 10.5's doesn't fit | the same |

So 10.7 to 26 all reach their menu in both. For 10.4 the test disk is as far as Apple's own downloads go; the owner's
install disc is needed to say more.

Runs: [first pass](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51405523719), [26 and 11 to 14 in uvm-vmm](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51418169752),
[10.7 to 10.15](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51431183734),
[10.12, 10.13 and 10.15 with the e1000 card, 10.9 with a Penryn CPU](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51443533983),
[10.8 to 10.10 in uvm-vmm](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51449536372),
[10.7 in QEMU](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51467526777),
[10.7 in uvm-vmm](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51477625751),
[10.4 to 10.6](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51471776918),
[10.6 in uvm-vmm](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51482096058). Pictures and serial logs are in the job logs.


## What the versions needed

Found while making them boot; the settings are in `compat/versions.json` and the VMM changes in `compat/vmm-patches/`.

| Versions | What was in the way | What fixes it |
|---|---|---|
| 26 | The kernel must move away from memory that the firmware uses, and 26 no longer boots with a fixed address | OpenCore `ProvideCustomSlide` and `EnableSafeModeSlide` |
| 10.15 and older | No virtio network driver | An Intel e1000 card. Patch 0001 gives ours the parts that Apple's driver checks: PHY registers, the link interrupt and the EEPROM signature |
| 10.12 and older | The recovery images use Apple's old partition map, some with 2048-byte blocks | `compat/ci/todisk.py` copies the volume to a GPT disk |
| 10.8 and 10.9 on QEMU | They hang with the host's processor model | `-cpu Penryn`. `uvm-vmm` needs nothing here |
| 10.7 | OpenCore's HFS+ driver can't read a file that lies on the disk in more than eight pieces, and the kernel cache on Apple's recovery image does | `compat/ci/rewrite.sh` writes that one file again in one piece |
| 10.7 in uvm-vmm | Its services wait for the machine's UUID. With none in the firmware, macOS makes one from the network card, whose driver loads only after those services | A real `SystemUUID` in OpenCore's `PlatformInfo` |
| 10.7 and older | No kernel address randomization, so the kernel has one fixed place, which the firmware occupies | OpenCore `AllowRelocationBlock` |
| 10.6 | The kernel stops at once, before it can print anything, on a processor it doesn't know; the newest it knows is Sandy Bridge | OpenCore presents a Nehalem (`nehalem` in `variants.json`) |
| 10.6 and older | The kernel keeps one page for the firmware's memory map and later frees memory by it; UEFI firmware of today makes a longer one | OpenCore `RebuildAppleMemoryMap` and `SyncRuntimePermissions` |
| 10.4 to 10.6 test disks | With two disks the kernel numbers them in either order, so the name of the root disk changes from boot to boot | OpenCore and the system on one disk, root `disk0s2` |
| 10.6 and older, 32-bit kernels | With PAE paging the processor loads four page directory pointers when paging starts, and the VMM has to do that when it emulates the register write | Patch 0002 |

## Still to run

These wait for a free Intel runner. Each is a request for `compat/ci/request.json`, one Mac job at a time.

| What it settles | Request entry | Time on the Mac (estimate) |
|---|---|---|
| 10.6 in uvm-vmm up to our own first program, now started in place of `launchctl` | `{"hv": "uvm", "versions": ["10.6"], "verbose": "1", "secs": "150"}` | about 15 min |
| 10.5 and 10.6 in QEMU with the system on one disk | `{"hv": "qemu", "versions": ["10.6", "10.5"], "verbose": "1", "secs": "150"}` | about 20 min |
| 10.5 in uvm-vmm. In a job of its own, because the earlier one lost contact with its runner | `{"hv": "uvm", "versions": ["10.5"], "verbose": "1", "secs": "150"}` | about 15 min |
| Installed 10.7 and 10.8 up to a command run through the agent | `{"hv": "uvm", "image": "installed", "versions": ["10.7", "10.8"], "variants": "plain", "verbose": "1", "secs": "300"}` | about 35 min |
| Everything once more with the final settings | `compat/ci/full.json` | about 2.5 h, over several jobs |

10.4 has nothing left to run without its owner's disc.

## Running the check again

`.github/workflows/compat.yml` boots each version on an Intel runner and says how far it got. It never runs by itself for
ordinary changes, because Intel runners are scarce and a full pass takes about two and a half machine hours. Start it:

- by hand: **Actions > macOS guest versions > Run workflow**. Leave the box empty for the full check (`compat/ci/full.json`), or paste a request
  such as `{"boot": [{"hv": "uvm", "versions": ["26", "10.15"]}]}` for a few versions. (The button appears once the
  workflow is on `master`.)
- from a work branch: change `compat/ci/request.json` and push.

A request entry takes `hv` (`uvm` or `qemu`), up to five `versions`, and optionally `variants` (names in
`compat/variants.json`), `secs` per boot, `verbose`, `nettrace` and `image: installed`. A version counts as booted when
its recovery screen is on the display (read with text recognition) or, for the test disks, when launchd has started our
first program. Each boot leaves its picture and serial log in the job log; `compat/ci/joblog.py` takes them out.

What each version needs (Mac model, OpenCore settings, network card) is in `compat/versions.json`.

## Where each version comes from

Only files that Apple itself serves are used, fetched from Apple at test time and never stored in this repository, a
release or a registry. Checked on 2026-12-23 by `compat/ci/inventory.py`.

| Version | Bootable recovery image from Apple | Full installer from Apple |
|---|---|---|
| 10.4 Tiger | none | none; only the 10.4.11 combo update for Intel |
| 10.5 Leopard | none | none; only the 10.5.8 combo update |
| 10.6 Snow Leopard | none | none; only the 10.6.8 combo update |
| 10.7 Lion | 10.7.5 (11G63) | `InstallMacOSX.dmg` on support.apple.com |
| 10.8 Mountain Lion | 10.8.5 (12F45) | `InstallMacOSX.dmg` on support.apple.com |
| 10.9 Mavericks | 10.9.5 (13F34) | none public (Apple's list of downloads leaves 10.9 out); Internet Recovery can install it |
| 10.10 Yosemite | 10.10.5 (14F27) | `InstallMacOSX.dmg` on support.apple.com |
| 10.11 El Capitan | 10.11.6 (15G31) | `InstallMacOSX.dmg` on support.apple.com |
| 10.12 Sierra | 10.12.6 (16G29) | `InstallOS.dmg` on support.apple.com |
| 10.13 High Sierra | 10.13.6 (17G65) | software update catalog |
| 10.14 Mojave | 10.14.6 (18G87) | software update catalog |
| 10.15 Catalina | 10.15 | software update catalog |
| 11 Big Sur | 11.6 (20G165) | software update catalog (11.7.11) |
| 12 Monterey | 12 | software update catalog (12.7.6) |
| 13 Ventura | 13 | software update catalog (13.7.8) |
| 14 Sonoma | 14 | software update catalog (14.8.10) |
| 15 Sequoia | 15.4.1 (24E263) | software update catalog (15.8.5) |
| 26 Tahoe | 26.6.2 (25G83) | software update catalog (26.7.5) |

macOS 26 is the last version for Intel. macOS 27 runs on Apple silicon only.

For a full 10.4, 10.5 or 10.6 guest, the disc has to come from its owner: a retail 10.5 or 10.6 DVD, or, for 10.4, the
grey install discs that came with an Intel Mac (the retail 10.4 DVD is PowerPC only).

## Guest agent and image build

`uvm` drives a guest through `uvm-agent` (see `spec/agent-protocol.md`). `uvm exec`, the build steps of `uvm.yaml` and the
runner host all go through it, so where the agent runs, commands and builds work, whatever GitHub's runner needs.

Tested so far on `macos-15-intel`: both builds of the C agent (one for 10.13 and later, one for 10.6 and later) pass the
protocol checks in `compat/agent/test.py` on the host. Disks for 10.7 and 10.8 build from Apple's packages without a VM in about 5 and 12 minutes,
and in uvm-vmm they start from their own disk up to launchd, which also starts the agent
([run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51480183403)). No command has run through the agent in a guest yet,
because the network and other services of the system didn't start on those disks. The cause is found by comparing files
([run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/51485276787)): Apple's `BaseSystemResources` package holds only a list, and the installer copies the listed files from the
recovery system. The start files of `configd`, `kextd` and `syslogd` and the driver that the desktop waits for are among them.
`installdisk.sh` now copies by that list too; a boot with it is still to come (see above).

| Guest | Agent | How a base disk can be made on Intel |
|---|---|---|
| 14 to 26 | Swift agent as shipped (built for macOS 14) | Apple's installer, run once in a VM. The system volume is sealed, so it can't be assembled from packages |
| 11 to 13 | C agent (`compat/agent`). Swift one only if its deployment target is lowered | same |
| 10.13 to 10.15 | C agent | unpack Apple's packages, or run the installer once |
| 10.7, 10.8, 10.10 to 10.12 | C agent | `compat/ci/installdisk.sh` unpacks Apple's packages into a disk with no VM and no clicks |
| 10.9 | C agent | an installer that its owner downloaded, or Internet Recovery inside the VM |
| 10.4 to 10.6 | C agent, 64-bit build from 10.6 up; 10.4 and 10.5 need an older Xcode for a 32-bit build | the owner's install disc |

`uvm build` itself starts from an IPSW, which exists only for Apple silicon. On Intel it starts from an existing disk or
image (`from: disk:` or an image reference), which is what the scripts above produce.

## GitHub's runner software

Read on 2026-12-23:

- GitHub documents macOS 11 or later for self-hosted runners.
- Runner 2.339.0 is built on .NET 8, whose supported list has macOS 14 and later; macOS 12 and 13 left it in 2024 and
  2025.
- The runner ships only Node 24, and Node 24's binaries need macOS 13.5 or later. JavaScript actions (`actions/checkout`
  included) therefore can't start on anything older, even where the runner itself does.

So macOS 14 is the oldest version that all three support, and 13.5 the oldest on which a normal workflow can be expected
to run (inferred from the build target, not tested). Older guests are for interactive use and for tests driven through
`uvm exec`, which doesn't need GitHub's runner inside the guest: a runner on the host, or in a newer guest, can start an
old guest and run commands in it.

## Apple silicon hosts

Read only. Nothing here was tested, since no hosted Apple silicon machine can boot macOS guests (see `hosts.md`).
Virtualization.framework decides this, not `uvm`, and it installs guests from Apple's IPSW files.

| Guest | Hosts | Source |
|---|---|---|
| 11 and older | none: macOS guests start with macOS 12 | Eclectic Light |
| 12, and 13.0 to 13.3 | macOS 12 or later. On M4, only with host macOS 15.2 or later | Eclectic Light |
| 13.4 to 15 | a host of the same version or later | MacStadium |
| 26 | macOS 15.6 or later; some 26.x builds also need a newer MobileDevice package (comes with Xcode) | MacStadium, Apple forum 819456 |
| 27 | macOS 26.6.2 or later (MacStadium); Apple says 26.6. macOS 15 hosts can't | MacStadium, Apple forum 830118 |

- `uvm` itself needs a macOS 14 host, so on Apple silicon its practical range is guests 12 to 27.
- An M4 host can't update a macOS 15 guest older than 15.4 to 15.4 or later; make a new guest instead.
- Installing an Xcode 27 beta on a macOS 26 host broke the installation of older guests in the summer of 2026
  (error 10007, forum 831868).
- Intel versions of macOS can't run under Virtualization.framework on Apple silicon at all.

Sources:
[MacStadium compatibility matrix](https://docs.macstadium.com/orka/orka-overview/compatibility-matrix),
[Eclectic Light, April 2026](https://eclecticlight.co/2026/04/29/virtualisation-on-apple-silicon-macs-is-different/),
[Eclectic Light on M4](https://eclecticlight.co/2025/04/21/the-perils-of-virtualisation-on-m4-macs/),
Apple developer forum [830118](https://developer.apple.com/forums/thread/830118),
[819456](https://developer.apple.com/forums/thread/819456),
[831868](https://developer.apple.com/forums/thread/831868),
[GitHub's runner requirements](https://docs.github.com/en/actions/reference/runners/self-hosted-runners),
[Node 24 build targets](https://github.com/nodejs/node/blob/v24.x/BUILDING.md),
[.NET 8 supported systems](https://github.com/dotnet/core/blob/main/release-notes/8.0/supported-os.md).
