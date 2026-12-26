# Tools and apps as layers

One folder for each tool: `uvm.yaml` builds its layer on Apple's recovery system, `sources.txt` pins what is downloaded, `install.sh`
runs in the VM during the build, `test.sh` does something real with the tool. What each one needs and what works: [docs/apps.md](../docs/apps.md).

```sh
layers/tools/prepare.sh node                     # downloads and checks the files that sources.txt names
uvm build -t node:26 layers/node
uvm run --rm node:26 -- node -p '6*7'
```

- **Versions** are pinned with SHA-256 sums. The last word of a line in `sources.txt` says whose sum it is: the maker's, GitHub's for a release
  file, or `computed` where the maker publishes none; that only shows that the file hasn't changed since.
  `layers/tools/lock.py layers node` takes the newest version.
- **Missing libraries:** apps link frameworks that recovery lacks. `prepare.sh` compiles empty stand-ins for them with zig: `ZIG`, one on the `PATH`, or on
  a Mac the one of the `cc` layer.
- **State** (caches, packages that a job installs) goes to the VM's own disk, `/Volumes/uvmwork`, in a folder for each tool. The layer's `env.sh`
  sets that: `. /Volumes/node/env.sh`. `UVM_STATE` picks another place.
- **No file of Apple's** is in a recipe or a layer made from it, with one exception, `clt`: it copies Apple's Command Line Tools from your own Mac, and such a
  layer must not leave it.

| Script | What it does |
|---|---|
| `tools/lock.py` | writes `sources.txt` with each tool's newest release |
| `tools/prepare.sh` | all that a recipe needs before `uvm build`, on a Mac or Linux |
| `tools/fetch.sh` | its first part: downloads and checks a tool's files |
| `tools/stubs.py`, `tools/adhoc.py` | the stand-ins, and their signature of the kind that Apple's linker makes |
| `tools/analyze.py` | reads the programs in a folder: Apple's libraries they need, the oldest macOS they run on, signatures, commands they call; compares with `base/` |
| `tools/lib.sh` | `check` and `same` for the test scripts |
| `base/` | names of what recovery 15.8.3 holds and lacks, from earlier sessions' logs |

`cc` and `basics` are ours: a C compiler that works without Apple's SDK, and the small programs that recovery lacks, compiled from source.

The Mac sessions that tested them and the analysis on Linux (`mac/`, `ci/`) are on the branch `claude/project-thread-apw05t`.
