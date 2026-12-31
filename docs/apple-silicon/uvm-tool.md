# uvm on Apple silicon: what the tool needs

For the uvm tool's thread. `uvm-start` on Apple silicon takes the same arguments, settings, events and exit statuses as the Intel one
(`vmm/tools/uvm-start.c`), so `DirectBootProcess` and the agent client can stay as they are.

Measured on an M5 Max with boot test 0.0.7, from the start of `uvm-start` to the answer of `echo` through the agent: 149 and 155 ms
with one layer. The same start without a window server, layer or network: 141 ms, the middle of five. A first web answer, with network: about 600 ms.

## Parts

`arm64-boot-test/build.sh parts DIR` makes the folder; it needs the macOS 15 SDK and runs on an Intel Mac too. Suggested place:
`libexec/macos-uvm/arm64/`.

| File | What it is |
|---|---|
| `uvm-start` | the monitor and the start command, arm64, with `com.apple.security.hypervisor` |
| `uvm-base-key` | asks Apple's key server for the key of the recovery image |
| `hostfs` | writes the base's disk |
| `uvm-init`, `uvm-net`, `uvm-window`, `uvm-where` | go into the guest. Their hashes go into the list of trusted programs, so a base belongs to exactly these files |
| `gvproxy` | the network, one process for each VM with `NET=1` |
| `licenses/` | for the PKG |

All of them must lie in one folder. A signature of your own is fine for `uvm-start`, `uvm-base-key`, `hostfs` and `gvproxy`. Don't sign the four guest
programs again after a base was made; the next `--make-base` would make it anew.

## The base

    uvm-start --make-base DIR

- Downloads 1.7 GB from Apple once (macOS 27.3.1, the version the loader was checked with) and leaves `base.img` (3 GB) and what belongs to it in
  DIR, about 5.4 GB in all. It takes no administrator password. Run again, it does nothing if the parts are the same.
- `base.img` is the IMAGE for a start. The files beside it are needed too: `kernel.raw`, `kernel-placed.raw`, `kernel-places.raw`, `devicetree.raw`,
  `base-trust.raw`, `base-volume.txt`. For an instance, link or clone the folder, not only the image. The base is always attached read-only,
  so instances can share it.
- `base.dmg`, `ramdisk.raw` and `trustcache.raw` are only for making it.
- The base holds Apple's files: never push it. An image is our layers and the reference to the base, as on Intel.

## A start

    CPUS=4 MEM=4096M NET=1 DISKS=/layer.img:ro,/work.img MORE_BOOT_ARGS=uvm.layers=2 EVENTS_FD=3 uvm-start DIR/base.img VMDIR

- Layers are HFS+ disks as on Intel, up to 11, read-only or writable. `uvm.layers=N` makes commands wait for all of them.
- A file `DISK.trust` beside a disk lists programs that the kernel shall trust. Only disks with Apple's own programs need it.
- The guest is arm64. Its commands need a valid signature; an ad hoc one is enough, as on any Apple silicon Mac.
- TERM asks the guest to shut down and ends with status 0, or with 14 when it took longer than 10 s. QUIT powers it off at once, status 14.
- The settings for more protection and more speed are in the usage text of `uvm-start` and in [decisions.md](decisions.md).
- Needs macOS 15 and a Mac that isn't a VM itself: GitHub's Apple silicon runners can't start it.

## Keeping what a VM writes

    ROOM=51200 uvm-start --make-base DIR
    WRITES=disk.writes uvm-start DIR/base.img VMDIR

- `WRITES` names a file, relative to VMDIR, as on Intel: the same format (`vmm/hv/src/lib/block_cow.c`), so uvm's code for it can read and refuse it the same way. What the guest writes to the system disk goes there, `base.img` is
  never written to, and the next start with the same file finds it. The file belongs to one `base.img`: with another one it starts empty.
- The system disk is still mounted read-only at first. `uvm-init writable FOLDER` in the guest makes it writable (5 ms), as on Intel.
- A base has free space only when it was made with `ROOM`, in MB. That takes no space on the Mac: `base.img` only looks longer. Without it the disk is full from the start.
- With such a file that isn't empty, the guest gets `uvm.check=1` and has `fsck_hfs` look at the disk first if the last VM was turned off.
- `WRITES=/dev/null` gives the VM a disk that it can write to, and nothing is kept.
- Without `WRITES` nothing changes. `ROOT=memory`, and so `UVM_VMM_SECURE=1` by default, is refused together with it.
- First trial on the owner's M5 Max on 27 December 2026, macOS 12.6.1, 512 MB of room: files of one start were there in the second and, after a hard power-off, in the third; what hadn't been synced was gone. First command after 219 ms with a
  new file, then 106 and 104. One stop with TERM took the full 10 s and ended with 14. Since then the guest closes its disk itself and halts at once ([decisions.md](decisions.md), "A stop that doesn't wait").
- With uvm 0.0.13 on the same Mac, 28 December 2026, macOS 27.3.1, 2 GB of room, all 11 checks passed: `run -d` 0.32 s, `stop` 0.21, `start` 0.22, `kill` 0.21, `run --rm` 0.26 to 0.28 s; what was written to `/opt` and to the work disk is there after stop and start, a start after `kill` is refused, `base.img` unchanged. `/opt` was lost in the first try, because it is a folder in memory for a VM without `WRITES`; with it, it's now a folder of the disk. Whether an app opens more slowly with it hasn't been measured.

## What the tool has to change

1. `DirectBootSession.init` refuses images that aren't amd64. On an arm64 Mac it should refuse those that aren't arm64.
2. `spec(uvmStart:)` copies `boot.kc` and `boot-uuid`; here nothing has to be copied.
3. `locateStart()` should look in `arm64/` on an Apple silicon Mac.
4. Making a base calls `--make-base` in place of `mkbase.sh`; no `sudo`.
5. The retry with the firmware path doesn't exist here. One retry with the same start is enough.

## Not known yet

- `build.sh parts` itself has not run yet; the app build makes the same files.
- TERM ended nothing in 0.0.7. The repair is in the code and waits for its first run on a Mac.
- Writable layers have only run in tests on Linux, and more than two layers only under emulation.
- `UVM_VMM_SECURE=1` works under emulation; 0.0.7 on the Mac still failed with it.

## When the tool opens windows

The app keeps three things between starts of the same base, and the tool should too, each in a folder that belongs to one base on one Mac:

- **macOS 11 and the graphics card** (from boot test 0.0.67): `--make-base` puts graphics drivers into the base, macOS 11.4's up to 11.3.1 and the full system's own from 11.4 on, and says so. Since 0.0.70 it does so by itself for 11.3 to 11.7.10; for the others `OLD_GRAPHICS=on` asks for it, and `OLD_GRAPHICS=off` turns it off everywhere. A base without them needs `SCREEN=plain` at its starts. A base of 11.0.1 to 11.3.1 with them isn't that macOS alone, so a tool should show it: graphics-before-11.4.md
- `UVM_SHADERS=FOLDER` for `uvm-start`: the shaders that this Mac's Metal compiles for the VM's window server and the framework, about 0.45 MB for each release of macOS. Without it every start with the graphics card pays for them again, 0.44 s on macOS 11.3 on an M5 Max.
- The list of files that a start reads from the system disk (`kept/ahead-*`, 0.17 MB for each app), 0.03 s.
- What the guest compiled for itself (`kept/warm-*`), which only the app writes and gives back today (`src/main.m`).
