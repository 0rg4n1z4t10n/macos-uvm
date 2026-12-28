# uvm on Apple silicon: the plan

The fast Apple silicon VMs of the boot test (`arm64-boot-test/`, owned by its thread) become a way for `uvm` to start images. This
page says what uvm takes, what is missing and what comes first. The boot test's side is in [uvm-tool.md](uvm-tool.md).

## What uvm takes, and how

- **The parts, as programs**, not as a library: `arm64-boot-test/build.sh parts DIR` makes `uvm-start`, `uvm-base-key`, `hostfs`,
  the guest helpers and `gvproxy`. It runs on Linux too. The PKG puts them in `libexec/macos-uvm/arm64/`. uvm runs `uvm-start` as it
  runs the Intel one: the same arguments (`IMAGE VMDIR`), settings (`CPUS`, `MEM`, `DISKS`, `NET`, `MORE_BOOT_ARGS`), events on
  `EVENTS_FD`, exit statuses and agent socket in `VMDIR/vsock`. So `DirectBootProcess`, the agent client, `exec`, `cp`, logs and the
  port publisher stay as they are.
- **The base:** `uvm-start --make-base DIR` makes `base.img` and the files that belong beside it (`kernel.raw`, `kernel-placed.raw`,
  `kernel-places.raw`, `devicetree.raw`, `base-trust.raw`, `base-volume.txt`). uvm keeps `base.img` as the image's `disk.img` and the
  other files in its `boot/` folder, as it keeps `boot.kc` on Intel. Nothing of it is pushed, as on Intel.
- **A start:** uvm makes `VMDIR/base/` with `base.img` (a hard link or clone of the instance's disk) and links to the files of `boot/`,
  and gives `VMDIR/base/base.img` as IMAGE, since `uvm-start` reads the files beside the image.

## Names

- An image keeps `arch: arm64` in its config, and its base says `layout: arm64-direct`, beside Intel's `hfs-kcboot`.
- References stay as they are (`ghcr.io/OWNER/NAME:TAG`); an arm64 build gets its own tag for now, such as `:TAG-arm64`. One name for
  both, as an OCI index with one manifest per architecture, comes once both kinds build and push.
- The `vmm` backend runs both: amd64 guests on Intel Macs, arm64 guests on Apple silicon. Images with an `arm64-direct` base go only
  to it, never to the Virtualization.framework backend.

## What is missing

1. **Writable disk:** done on Linux, to try on a Mac. uvm makes the base with `ROOM=51200` (50 GB that the guest sees free, no
   space on the Mac) and starts every instance with `WRITES` set to its `disk.writes`, the same file and refusals as on Intel
   (another base, or a VM turned off without a sync). The VM's `base.img` is a hard link to the image's disk, so that the file's
   name for its disk holds; a copy keeps the disk's times. Bases made by uvm 0.0.13 have no room: `uvm recovery base` makes it again.
2. **Network:** `NET=1` starts the boot test's own `gvproxy`, as uvm's `NET=user` does on Intel. To check that one VM can't reach the Mac.
3. **Exec with exit code:** the agent is the same `uvm-init` agent, so `uvm run IMAGE -- CMD` streams and returns the code. To try on a Mac.
4. **Builds:** `from: recovery` on Apple silicon runs `--make-base`, then the build steps in a VM; push and pull as on Intel.
5. **GitHub's Apple silicon runners can't start these VMs** (they are VMs themselves): there they build, make disks and test uvm's
   commands with a stand-in for `uvm-start`. A real start happens on Pedro's MacBook.
6. Both starts stay possible: the fast one, and with every check (`UVM_VMM_SECURE=1`).

## First small release

`uvm run IMAGE -- CMD` on Apple silicon for an image imported from a `--make-base` folder, with the parts in the PKG. Tested on Linux
with the stand-in VM (`scripts/test-ports.sh`, `UVM_VMM_ARCH=arm64`), built on a GitHub Mac, started once on Pedro's MacBook. Then
`uvm build` with `from: recovery`, push and pull, `-it`, ports, and the GitHub runner.
