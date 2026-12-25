## Runner images on the macOS recovery base

Everything in 0.0.8, plus what GitHub Actions runners in uvm VMs need on Intel Macs: a runner image, a way to hand each
VM its job's one-time config, a writable layer of its own for every VM, and boot arguments per image and per run.

### New

- **`examples/runner-recovery`**: an image with GitHub's Actions runner (as GitHub ships it, with its .NET runtime and
  Node) and the few services of Apple's that its TLS needs (`services: [runner]`, made on each Mac from its own base and
  never pushed). `uvm-runner` starts one VM of it per job with `uvm run --rm -v DIR:uvm-runner:ro IMAGE --
  /Volumes/actions-runner/uvm-run.sh`.
- **`-v HOST_DIR:TAG:ro` on the recovery base**: the VM gets a read-only copy of the folder at `/Volumes/TAG`, up to
  256 MiB, made when it starts. On the Mac only you can read the copy, and it is deleted with the VM. Later changes to
  the folder don't reach the VM. Other `-v` forms are still refused for these images.
- **`layer: {writable: true}`** gives every VM its own copy of the image's layer, read-write, deleted with the VM, so
  several VMs of one image never see each other's writes.
- **`services:`** names layers of Apple's services by recipe (`runner`, `network`, `code-signing`, `all`, ...). The
  base itself now starts none of Apple's launchd jobs, only uvm's own.
- **Boot arguments**: `boot-args: [debug=0x100]` in a `uvm.yaml` for every start of the image and its build steps, and
  `uvm run --boot-arg ARG` for one VM. They come after uvm's own; the `uvm.*` arguments stay uvm's.
- **Licence texts in the runner image**: GitHub's runner, the .NET runtime at the runner's own version and Node, in
  `/Volumes/actions-runner/licenses`.

### Changed

- The switch to Apple's launchd in a VM no longer starts Apple's jobs unless the image names them. An image that ran
  `hdiutil` or `codesign -v` after the switch adds `services: [disk-images]`, `services: [code-signing]` or `services:
  [all]` to its `uvm.yaml`. Every Mac makes its base again on the first build or start after the update.

### Known limits

- A runner VM reaches GitHub through a network card, which uvm gives a VM only when the VMM runs as root for now. On
  GitHub's own Macs that works; on your own Mac it comes in the next release, with a network that needs no root.
- uvm starts one VM at a time on an Intel Mac.

### Tested
