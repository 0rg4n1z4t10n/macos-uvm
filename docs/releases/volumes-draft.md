## Shared folders on Intel

Everything in the `from: host` release, plus `-v` for Intel images, on the macOS recovery base and on `from: host`.

### New

- **`uvm run -v HOST_DIR:GUEST_DIR[:ro]`** on Intel shares a folder of this Mac with the VM, live and both ways:
  what the Mac changes shows in the guest, and what the guest writes lands on the Mac. With `:ro` the guest can read
  the folder but every write fails there. `-v HOST_DIR:TAG[:ro]` puts it at `/Volumes/TAG`. Up to seven folders per
  VM. `uvm start` and `uvm restart` share them again.
- **`volumes:` in `uvm.yaml`** works for images built `from: recovery` or `from: host`, written as for `-v`. As with `ports:`, they
  are used by every `uvm run` of the image on the Mac that built it, and are never pushed.
- **`-v DIR:TAG:ro`**, which earlier releases turned into a disk image copied at each start, is now the live folder at
  the same place, `/Volumes/TAG`, with nothing copied.
- **`GUEST_DIR` can be any folder of the guest**, `-v .:/src` included. uvm makes it if it is missing; what that writes
  to the guest's system disk belongs to the VM and goes with it, and the image stays as it is.
- **Folders are mounted in hundredths of a second.** One command in the guest makes and mounts all of a VM's folders,
  without loading `mount_virtiofs`: two folders took 0.04 to 0.06 s on GitHub's Macs, where they took 1.5 to 5 s.
  `uvm run --timing` shows it as `mount`.
- **A VM keeps what it writes, as a docker container does.** Its changes to the system disk (in any folder made writable
  with `/usr/local/uvm/uvm-init writable DIR`, which `-v` does for its folder) and its `/Volumes/uvmwork` disk stay
  through `uvm stop`, `uvm start` and `uvm restart`, and go with `uvm rm` or `--rm`. A new `uvm run` starts with
  neither. Earlier, both were lost at every start. `uvm stop`, `uvm restart`, the end of a `uvm run` command and every
  saved layer run `sync` in the guest first, so the last writes are kept; `uvm kill` and `uvm stop -f` turn the VM off
  as it is.
- **A VM turned off without that sync isn't started again with its changes to the system disk**: after `uvm kill`,
  `uvm stop -f`, or uvm or the Mac ending while the VM ran, macOS may find that volume damaged (one of three such
  starts gave no answer). `uvm start` says what happened (`writes-unclean`); `uvm rm NAME` + `uvm run` start fresh, or
  deleting the instance's `disk.writes`, as the message names it, keeps the instance and its `/Volumes/uvmwork`, which
  the guest checks with `fsck_hfs` before it mounts it. A VM that wrote nothing to its system disk starts as before.
- **A start that would lose them is refused**: when the VM's system disk was replaced since they were written (its base
  made again), `uvm start` says so (`writes-mismatch`), and `uvm rm NAME` + `uvm run` start fresh.
- **A build step that writes to the system disk fails** (`build step N wrote to the system disk, outside /Volumes/uvmdata`),
  since only the layer goes into the image and those files would be lost. Write under `$UVM_DATA` instead.
- **`/tmp/uvm-UID`**, where VMs keep their sockets while they run, must be a folder of yours that nobody else can open;
  uvm makes it so, and refuses a symbolic link or someone else's folder there.

### Updating

- **An image whose base predates shared folders gets its base made again**, once, the first time it runs with `-v`
  or `volumes:`. uvm says so in one line (`this image's base predates shared folders ...: making the base again`).
  The image's layers stay as they are. The first build after updating makes the new base anyway; an image built
  since then, or pulled since then, needs nothing. For a `from: host` image the new base is listed again from this
  Mac's files, which takes about 15 s for `full`; it still needs the same build of macOS.

### Limits

- **Many small files are slow**: each new file made in a shared folder takes 7 to 22 ms in the guest.
- **After about 3,000 files change on the Mac at once**, a command in the guest may still see some of the old ones for
  12 to 17 seconds. A few changes show in the next command.
- **Programs in the guest that watch files** (fsevents) don't learn of the Mac's changes.
- **Files you own on the Mac belong to root in the guest.**
- **Only macOS 15 guests have been tried**, and only on the recovery base: `-v` on `from: host` hasn't run on a Mac yet.

### Tested

- **On Linux:** uvm's side (`-v` from the command line to the guest's agent, `:ro` passed on, `/Volumes/TAG` for a tag,
  a missing folder and two folders for one place refused, all folders of a VM made and mounted by one `uvm-init share`,
  a base whose agent lacks it made again, an old base noticed before the VM starts, the system disk's changes kept across stop, start and restart in
  the instance's folder and deleted with rm and --rm, a start refused when the system disk changed or the VM was killed
  after it wrote to it, and allowed again once `disk.writes` is deleted, `/tmp/uvm-UID`
  refused as a symbolic link, someone else's or open to others, and a `from: host`
  image's old base made again from this Mac's files, not from recovery), with uvm-start
  replaced by a stand-in; the VMM's virtio-fs device and its file server, unit tests and fuzzing.
- **On GitHub's Intel Macs with a macOS 15 guest** (the VMM thread): shared folders work both ways, and the limits above
  were measured there.
- **On an Intel Mac with the installed PKG** (RESULT): `-v` shows the Mac's files in the guest, a change on the Mac shows
  in the next command, `:ro` refuses a write in the guest, a write in the guest shows on the Mac, `-v HOST_DIR:/src`
  works and a file written there in the guest shows on the Mac, files in `/opt` and `/Volumes/uvmwork` survive stop and
  start and are gone after rm and a new run, a VM killed while it writes to `/opt` and `/Volumes/uvmwork` refused at
  its next start and started once `disk.writes` is deleted, with `/Volumes/uvmwork` mounted (RESULT), two folders at new paths mounted by one `uvm-init share` (RESULT s),
  an image without its base's agent record gets the base again in one line,
  and `volumes:` in a `from: recovery` uvm.yaml.

### Needs

As in 0.0.6: an Intel Mac with macOS 15 and a Recovery volume, and `sudo` once to make the base.
