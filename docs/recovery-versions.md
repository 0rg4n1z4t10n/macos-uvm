# `from: recovery` with a macOS version

What `uvm` needs so that a manifest can name any macOS from 10.8 to 26 as its base on an Intel Mac. Read against `claude/uvm-from-host-nnsngh`
(c0bee0e4) and `claude/project-thread-zzi2w0` (2d7ad5d3) on 2026-12-25. This was the proposal. All three steps are written as patches now:
`compat/uvm-patches/` for `uvm` (0001 versions and builds, 0002 `uvm recovery add` and `ls`, 0003 10.8 to 10.15) and `compat/uvm-vmm-patches/` for `vmm/`
(bases from HFS+ images, and `uvm-start` for 10.x). `compat/ci/uvm-check.sh` tests them on a Mac.

## In short

- **Direct from Apple:** the newest version of each major release from 10.8 to 26, and for 11 to 26 the first one too. All 26 files of the table came
  whole today, in 2 to 21 seconds each (four took 40 seconds to two minutes) on GitHub's Linux machines; 0.4 to 1.4 GB to keep.
- **Needs a file from the user:** the first versions of 10.8 to 10.15, and other old ones between the first and the last. Apple has taken them down.
- **Interface:** the spelling that exists, `recovery:VERSION`, taken at its word, a table in `uvm` that knows Apple's address and the SHA-256 for each version, and one
  new command, `uvm recovery add FILE`, for the rest.

All of macOS as a base, in a version that the Mac doesn't run, would be the next step: [full-macos.md](full-macos.md).

## What the user writes

```yaml
from: recovery              # this Mac's own, as today
from: recovery:15           # the newest 15 that uvm knows; this Mac's own if it runs 15, as today
from: recovery:15.0         # exactly 15.0
from: recovery:10.13        # the newest 10.13: up to 10.15 a major release has two parts
from: recovery:17A365       # exactly this build: the way to the first 10.13, which is also just called "10.13"
from: recovery@sha256:HEX   # exactly this file, as today
```

A version that has no source ends with the way out, before anything is downloaded:

```
uvm: Apple no longer offers macOS 10.13 (17A365). If you have its installer:
     uvm recovery add "Install macOS High Sierra.app"
```

`uvm recovery add FILE` takes `Install macOS ….app`, `InstallESD.dmg`, `InstallAssistant.pkg` or `BaseSystem.dmg` with its `.chunklist`, finds the recovery system in it, checks
Apple's signature on the chunk list and every chunk (`Chunklist` in `AppleRecovery.swift` does both), and keeps it in the cache folder that downloads use. Then the manifest line above works on that
Mac. Without a good signature it refuses. The manifest names a build and never a path, so it stays the same for everybody; each Mac needs the file once.
`uvm recovery ls` would list the versions, where each comes from and what is already here. It isn't needed for the first step.

## The table

**186 versions** since 25 Dec, 15:30Z: every public version of 11 to 26 whose whole update Apple still serves (178), and the last builds of 10.8 to 10.15. Linux machines read them all again in
20 minutes (`.github/workflows/compat-catalog.yml`). What follows are the builds that the tests on Macs are about.

`compat/recoveries.json` is ready to be shipped with `uvm`: version, build, size and SHA-256 of `BaseSystem.dmg`, and either

- `update`, the address of the whole update on Apple's server. It is a zip of 11 to 18 GB, of which only the recovery system is read (`compat/ci/base-from-zip.py`: ranges of the
  file, then a "patch to nothing" in pbzx from 12 on; the chunk list beside it is signed by Apple), or
- `board`, `mlb` and `os`, the question to Apple's recovery service.

| macOS | Build | From | File | Starts in our microVM |
|---|---|---|---|---|
| 26.7.5 | 25G450 | whole update | 1.5 GB | yes |
| 26.6.2 | 25G83 | recovery service, or whole update | 1.0 GB | not tried |
| 26.0 | 25A354 | whole update | 1.4 GB | yes |
| 15.8.5 | 24H350 | whole update | 1.3 GB | yes |
| 15.4.1 | 24E263 | recovery service | 0.9 GB | not tried |
| 15.0 | 24A335 | whole update | 1.3 GB | yes |
| 14.8.10 | 23J643 | whole update | 1.2 GB | yes |
| 14.6.1 | 23G93 | recovery service | 0.8 GB | not tried |
| 14.0 | 23A344 | whole update | 1.2 GB | yes |
| 13.7.8 | 22H730 | whole update | 1.2 GB | yes |
| 13.4.1 | 22F82 | recovery service | 0.7 GB | not tried |
| 13.0 | 22A380 | whole update | 1.1 GB | yes |
| 12.7.6 | 21H1320 | whole update | 1.1 GB | yes |
| 12.5.1 | 21G83 | recovery service | 0.7 GB | not tried |
| 12.0.1 | 21A559 | whole update | 1.1 GB | yes |
| 11.7.11 | 20G1443 | whole update | 0.6 GB | yes |
| 11.6 | 20G165 | recovery service | 0.7 GB | not tried |
| 11.0.1 | 20B29 | whole update | 0.7 GB | yes |
| 10.15.7 | 19H2 | recovery service | 0.5 GB | yes |
| 10.14.6 | 18G87 | recovery service | 0.5 GB | yes |
| 10.13.6 | 17G65 | recovery service | 0.5 GB | yes |
| 10.12.6 | 16G29 | recovery service | 0.5 GB | yes |
| 10.11.6 | 15G31 | recovery service | 0.5 GB | yes |
| 10.10.5 | 14F27 | recovery service | 0.5 GB | yes |
| 10.9.5 | 13F34 | recovery service | 0.5 GB | yes |
| 10.8.5 | 12F45 | recovery service | 0.5 GB | yes, the last 21 starts in a row; 3 of 6 stopped before a fix |

- **"Starts"** is from the [test on Macs](guest-versions.md#results-of-the-fast-start). The builds without it weren't tried there; other builds of the same release run.
- **All other versions from 11.0.1 on** can join the table: [The Apple Wiki](https://theapplewiki.com/wiki/OTA_Updates/Mac) lists the whole update of each, in the rows without a
  prerequisite. The twelve tried all work. `compat/ci/support-check.sh BUILD` checks one on Linux and prints its line.
- **An image needs no new field.** It holds the SHA-256 of the file already (`BaseImage`), so a Mac that pulls it finds the address by that hash in its own table. If the hash isn't there,
  the error should say "update uvm", or name the build to add by hand.
- **Order of the search:** the cache, this Mac's Recovery volume if its hash or build fits, the table, then today's question to the recovery service. That last one can't pin a version: it
  gives what Apple chooses, today 26.6.2, 15.4.1, 14.6.1, 13.4.1, 12.5.1 and 11.6.

## What stops it today

| Where | What happens | What to change |
|---|---|---|
| `RecoveryBase.fetch` | Takes the part before the first dot, so `recovery:10.13` asks for "10" and finds nothing | `AppleRecovery.majorVersion` does it right |
| `RecoveryBase.fetch` | `recovery:15.0` counts as 15 and gives another version without a word | Exact versions through the table, or an error |
| `RecoveryBase.fetch` | A pulled image on 10.8 to 10.14 or 26 asks with its board alone, but Apple needs the serial number's end too (up to 10.14), or `latest` (26) | Look up the hash in the table |
| `AppleRecovery` | No way to read one part of a zip on Apple's server | A port of `base-from-zip.py`: ranges, zip64 directory, pbzx and xz |
| `mkbase.sh` | Wants an APFS image with a Preboot volume. Apple's files of 10.8 to 10.15 are HFS+ with the kernel in the system folder | The steps of `compat/test/base.sh` from "HFS+ disk, or an APFS one" on, with `find-kernel.py`; `hostbase.sh` and `base-spec.sh` know both already |
| `uvm-start` | No firewall setting for 14 and older, no devices for 10.x | Patch 0004 of the series in `/mnt/project-files/versions/` |
| `uvm`'s start | Our name for the network card needs Apple's check changed (`NETKEY`) only from 14 on; on 11 to 13 the tests leave `NETKEY` empty | Set it by the base's version |
| `uvm`'s memory | The tests give 10.8 to 10.13 2 GB; more wasn't tried on the fast start | 2 GB as the default there |
| `AgentClient` | Talks over vsock, which only 11 and later have. On 10.x the agent speaks over a small shared disk, `VMDIR/vsock/line`, in frames for several streams at once (`agent_mux.c`) | The other side of it, as `StreamEndpoint` and `DiskLine` in `uvmctl.py` |

## Smallest steps, in this order

1. **11 to 26 by exact version**: the table, the range reader, the hash lookup, and an error for what isn't in it. The start needs only the firewall setting and `NETKEY`.
   It also makes a base for any supported macOS on any Intel Mac, whatever it runs itself.
2. **`uvm recovery add`**: small, as the signature check and the cache are there.
3. **10.8 to 10.15**: `mkbase.sh` for HFS+ images and the agent over the disk line. The larger piece.

GitHub's runner needs macOS 13.5 or later in the guest ([guest-versions.md](guest-versions.md#githubs-runner-software)), so older bases are for `uvm run` and builds.

## Files the user has to bring

First versions, by build. None of these files was tried, since nobody has brought one yet. The recovery system in them should have the same form as the last versions'.

| Version | Build | What to look for |
|---|---|---|
| 10.15 | 19A583 | Install macOS Catalina.app |
| 10.14 | 18A391 | Install macOS Mojave.app |
| 10.13 | 17A365 | Install macOS High Sierra.app |
| 10.12 | 16A323 | Install macOS Sierra.app |
| 10.11 | 15A284 | Install OS X El Capitan.app |
| 10.10 | 14A389 | Install OS X Yosemite.app |
| 10.9 | 13A603 | Install OS X Mavericks.app |
| 10.8 | 12A269 | Install OS X Mountain Lion.app |

An installer from the App Store says its build only inside: small ones of about 20 MB hold no system and can't be used.
