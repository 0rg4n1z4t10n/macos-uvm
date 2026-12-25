## Apple silicon (draft)

**Apple silicon: not yet run from this package.** uvm's own start on Apple silicon was measured with the boot test app
(about 0.15 s from the start of `uvm-start` to the first command's answer on an M5 Max), but the uvm tool has not run it
from the PKG yet. `scripts/test-apple-silicon.sh` is the first such run.

- **Same commands as on Intel:** `uvm build` on `from: recovery`, `uvm run`, `uvm run -d`, `uvm exec`, `uvm cp`,
  `uvm stop` and `uvm push` work the same way, through the vmm backend and Apple silicon's own `uvm-start`.
- **Images are arm64.** A `from: recovery` image built on Apple silicon is an arm64 image and runs only on Apple silicon;
  one built on an Intel Mac stays amd64. A tag can hold both.
- **The base:** on the first build or pull, uvm runs `uvm-start --make-base`, which downloads **1.7 GB from Apple
  once** (parts of Apple's macOS 27.3.1 restore image) and uses about **5.4 GB** on disk in uvm's cache
  (`cache/bases/arm64`). uvm says so before it starts. It needs no administrator password, and later builds reuse it.
- **Nothing of Apple's is published:** the base is made on each Mac and never pushed, as on Intel. A pushed image holds
  our layers and the base's reference (the SHA-256 of Apple's recovery system).
- **Each instance shares the base:** it is attached read-only, and an instance gets clones of it, so a new instance takes
  no space until it writes.

### The test script

`scripts/test-apple-silicon.sh`, run with the installed PKG, asks nothing. It first prints what it will download and
change, then:

1. builds the recovery example as an arm64 image (making the base first, if it isn't there),
2. runs a command in it and checks its exit code, output and stdin,
3. checks the image's layer: the build's file is there, its `bin` folder is on PATH and it is read-only,
4. starts it in the background, runs commands with `uvm exec` and copies files in and out with `uvm cp`,
5. stops it, lists what `uvm push --dry-run` would publish (the layer only), and removes the image and the instance.

The base stays for later runs; deleting `cache/bases/arm64` gets the space back.

### Needs

- An Apple silicon Mac with macOS 15 or later that is not itself a VM (GitHub's Apple silicon runners are VMs, so they
  can't start these VMs).

### Not yet

- A window for the VM (Safari, other apps) is the next step; nothing here rules it out.
- Pausing a VM: Apple silicon's `uvm-start` has none yet, so a build copies its layer after remounting it read-only,
  without a pause.
- Layers are made anew as the user, without `sudo`: their files belong to the user in the guest.
