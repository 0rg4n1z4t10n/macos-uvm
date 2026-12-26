# Notes from the uvm tool stream on chapters 5, 6 and 10

Read against the tool stream's own runs on 25 December. Times in UTC.

## Chapter 6: images, the registry and the command line

- **0.0.7 needed three Mac runs, not one.** The first (51790346079) failed on one check on both macOS versions: a second
  VM was refused before the port check could see the port taken, because uvm starts one VM at a time on Intel Macs. uvm
  now says so itself (`vm-running`: "another VM is running on this Mac ... `uvm ps` lists it"), and the port check got
  its own program on the Mac to hold the port. The second run (51817111031) failed on that program: it bound without
  SO_REUSEADDR and died on "Address already in use". The third passed. 41 of 42 checks passed in each failed run.
- **A release stopped before any VM** (51812192991): the PKG lacked the licence texts of edk2's `OvmfPkg` and `Bhyve`.
  The firmware build's cache key never changed, because its sparse checkout didn't hold the workflow file it hashed.
  Since then a Linux job checks every licence text the PKG installs, before a Mac is asked for.
- **0.0.8's first CI failed on Linux, in the PKG build** (51830835317): the Linux build's own CoreFoundation header and
  stub hid functions that the VMM's folder watcher needs. Fixed in the stubs, checked by building the VMM there.
- **0.0.8 on the Mac**: 48 of 48 checks on macOS 15 and macOS 26 (51832348407). `from: host` builds in 60 to 62 s, pulls
  in 3 to 5 s, and starts its first command in 5.7 s (macOS 15) and 4.2 s (macOS 26).
- **Swift built on Linux doesn't run on a Mac yet.** The macOS 26 job of 0.0.8's release ran uvm as Linux built it:
  it crashed at once on `--version`, with the Objective-C runtime reporting a Foundation class "implemented in both"
  Apple's Foundation and the copy in the program. Linux's PKG layout and signatures also differ from the Mac's. The
  released PKG is built on a Mac.

## Chapter 10: a real GitHub Actions job

- **"uvm-runner hasn't run a real job through the released package"** is being done for 0.0.9, and it found two
  things that the hand-made runs of chapter 10 never met, because those gave the VM a network card in other ways:
  - The image build's VM had no network card at all, so the runner couldn't be downloaded into the layer (Mac
    session 51845337792). uvm-runner, too, started its VMs without one.
  - **A network card through `sudo` keeps uvm from its own VM.** With `NET=1` the VMM runs as root, so its vsock
    sockets belong to root, and uvm, running as the user, never reaches the agent: "guest vsock not reachable" for
    600 s (51848026467). Root's network would have needed more root-only code just for CI.
  - So 0.0.9 gives VMs a network without root: gvproxy (gvisor-tap-vsock), started by uvm-start as the user, on a unix
    datagram socket that the VMM's network card writes to. Built from its source with a filter: a VM reaches the
    internet but none of the Mac's own addresses, its networks, loopback, carrier NAT, multicast or other unrouted
    addresses, by the final address, for TCP, UDP and ping, unless whoever starts the VM sets `UVM_NET_LOCAL=1`. The
    guest's request to open ports on the Mac (gvproxy's port API) is behind a token it never sees, and gvproxy's way
    to the Mac's 127.0.0.1 is gone. Checked on Linux first, with a Linux guest on our VMM under KVM (usernet.yml,
    51854095538): address by DHCP, GitHub by name, the host refused.
- **The job's one-time config** reaches the VM as a read-only copy of its folder: `-v DIR:uvm-runner:ro` makes a small
  disk named `uvm-runner` at start, readable only by the user on the Mac, deleted with the VM.
- **Each VM writes to its own copy of the layer** (`layer: {writable: true}`), so jobs from one image share no writes.
- **The public image's layer holds no git or gzip** of the test Mac's: it is built in the VM with `GIT=none`, from
  GitHub's runner as GitHub ships it, its .NET runtime and Node, the licence texts of all three, and our scripts.
  5,085 files and 5 links, 285 MB, listed file by file in CI before its first push.

## Chapter 5: recovery and layers

- Nothing to correct from the tool stream's side. Two things from 0.0.9 belong after "Layers": `services:` names the
  layers of Apple's services an image needs (`runner`, `network`, `code-signing`, `all`), made on each Mac from its own
  base and never pushed; and boot arguments can be set per image (`boot-args:`) and per run (`--boot-arg`).
