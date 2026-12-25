## Images from this Mac's own macOS: `from: host`

Everything in the docker-like release, plus a second base for Intel images: the macOS that the Mac itself runs,
on Intel Macs with macOS 15 or macOS 26.

### New

- **`from: host`** in a `uvm.yaml` builds an image on this Mac's own macOS instead of Apple's recovery. Nothing is
  downloaded and nothing of macOS is copied: the VM reads the Mac's system files while it runs, and its kernel is
  the Mac's own. `from: host` (the same as `host:full`) shows the VM the Mac's full system volume, which has what
  recovery lacks, such as zsh and git's stub; `host:small` shows only the command line tools and what they need.
  `layer:`, `provision:`, `ports:` and `uvm push`/`pull` work as with `from: recovery`.
- **macOS's own users have names in the VM** (root, `_trustd` and the rest that macOS ships, none with a
  password), so tools that look a user up by name work, such as `codesign -v`.
- **Start time** is about the same as recovery's. From the start to the first command's answer, measured on
  GitHub's Intel Macs: 1.91 to 2.44 s against 1.75 to 2.03 s for recovery on two Macs, and 3.05 to 3.20 s against
  2.60 to 2.67 s on a slower one.
- **Disks without hdiutil**: for every base, the work disk and a build's layer are now written by uvm's own tool
  (hostfs) instead of `hdiutil create`, and at the end of a build zeros go over what the steps deleted instead of
  making the layer again. hdiutil is still used where uvm reads a disk on the Mac.
- **The first build on a version of macOS lists its files once**: about 15 s for `full`, 1 s for `small`. The
  list is kept in uvm's cache folder until macOS is updated. The first start of a new base takes about 2.5 s
  longer, once.

### What is pushed

An image built `from: host` holds none of Apple's files. Its base is a recipe: the macOS version and build, a
hash of what the system volume holds (names, modes, owners and sizes, no times) and the kernel's hash. Only the image's own disks are uploaded, as with
`from: recovery`. `uvm push` hashes the Mac's system files that are as large as a file in one of the image's
disks, and refuses the push if a disk holds a copy of one of them or a file at one of their paths.

### Limits

- **An image runs only on Intel Macs with the same build of macOS** (for example 24H241) and the same system files.
  `uvm pull` and `uvm run` on another Mac say which build the image needs and stop with exit code 3. A Mac with
  the same build whose system files differ from the image's is refused the same way, with a message that says
  so. After a macOS update, `uvm run` says that the image has to be built again.
- **`services:` doesn't work with `from: host` yet.** `uvm build` refuses it, because handing the VM over to
  Apple's launchd ends a VM on the Mac's files. Use `from: recovery` for images that need Apple's services.
- Two GitHub Macs of the same build, installed from separate images, agreed on the hash of the system files; a
  separately installed Intel Mac hasn't been compared yet.
- `secure: true` and `uvm run --secure` need `from: recovery`.
- `-v` isn't available, as with recovery's base.
- Files whose names aren't ASCII (18 of a whole macOS's 291,577) and files that this user can't read (85) are
  left out.
- Intel only, macOS 15 and macOS 26. On macOS 26 the base keeps the library cache's signature in one part, as
  the faster start that two parts give on macOS 15 isn't available there yet.

### Also in this release: no Apple services in recovery's base

Recovery's base now starts none of Apple's launchd jobs either. Process 1 is uvm's own, as before, and when a
layer's `services:` hands the VM over to Apple's launchd, launchd starts only uvm's three jobs (agent, network,
name service) and the services the layer names. Apple's job files stay in the base, in
`/System/Library/LaunchDaemons.uvm-disabled` and `LaunchAgents.uvm-disabled`, so a layer's service that needs
one of Apple's daemons has to name it. Bases made with `secure: true` keep amfid, trustd and dirhelper. Nothing
in uvm or its tests relied on Apple's jobs running in recovery's base. The base is made again on the first build
or run after updating.

### Tested

Tested on Linux (manifest, recipe and push checks; hostfs and the base's file lists). The host files thread's
run 51759929634 (script 031) builds it on both kinds of Mac.
