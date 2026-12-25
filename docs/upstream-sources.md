# Patches instead of copies of other projects

The owner's suggestion of 25 December 2026: keep our changes as patches, and download the exact version that they are for when we build. This is the list, the plan and the tool. The build isn't switched yet.

## What we have today

| Project | How it is here | Pinned | Then |
|---|---|---|---|
| EDK II | 4 patches, `vmm/firmware/patches` | commit | Done. Its submodules are pinned by it |
| OpenCore and its EDK II (`audk`) | 2 patches, `vmm/opencore/patches` | commits | Done |
| XNU, `bootstrap_cmds`, `AvailabilityVersions`, `libdispatch` | patches, `vmm/kernel` | tags and commits | Done |
| QEMU, for tests | 2 files of ours that it compiles | tag only | Add the commit |
| **HyperKit** | **130 files copied into `vmm/hv/src`, 52 of them changed** | commit 3cb0d547 | **14 patches; see below** |
| HyperKit again | 3 files copied into `arm64-boot-test/pci` | commit 3cb0d547 | Goes away once both use the same virtio code; no patches of its own |
| FreeBSD's bhyve | 6 files copied into `vmm/hv/src` (e1000 card, screen, virtio console) | no commit written down | First find the commit that each came from. Until then they stay files |
| EDK II, for `UvmPkg` | 3 adapted files | commit 362814fc | Stay: two are lists of parts, the third a short reset vector |
| Go and Swift packages | not copied | `go.sum`, `Package.resolved` | Done |

## HyperKit

[series.py](../vmm/ci/series/series.py) makes the patches, applies them and proves that the result is the same. [hyperkit.toml](../vmm/ci/series/hyperkit.toml) says which file belongs to which subject.

    vmm/ci/series/series.py prove vmm/ci/series/hyperkit.toml vmm/hv/src

On Linux, on the VM monitor's branch at 173a1e84: 130 files the same, byte for byte, from 14 patches of 11,786 lines; the 38 other files of `vmm/hv/src` stay as they are. It holds for three more branches too.
The first run, with the download of 1.4 MB, takes 1.6 s, later ones 0.8 s.

- **One patch for each subject**, and each file in one patch only, so patches never disagree. The program compiles with all of them, not with some.
- **The commit is the checksum.** Git names a commit by its content, and the tool lets git check what it fetched.
- **It works without the original.** `urls` takes more than one address, and `UVM_SERIES_CACHE` is a folder that GitHub's cache can keep between runs.
- **Licences stay.** A patch holds lines of the file that it changes, so it has that file's licence, and the installer keeps all notices.

### The order

1. The VM monitor's functions that are wholly ours move to files of our own ([licences.md](licences.md) has the list). About 1,200 lines leave the patches.
2. A mirror: a fork of `moby/hyperkit` under our organization, as second address. The same for OpenCore, `audk` and the XNU repositories, whose scripts take one address today. EDK II has its fork.
3. A quiet point between two releases, with the open branches of the VM monitor merged: a branch that still changes a copied file can't be merged afterwards without work.
4. The switch, in one commit: `vmm/hv/src` keeps our own files; `vmm/hv/patches` gets the series; the Makefile applies it to `build/src` when a patch has changed; REUSE.toml lists 14 patches instead of 130 files;
   the installer takes HyperKit's notices from the commit. The proof runs before and after, and the program built before and after has to be the same.
5. `vmm/ci/check.sh` proves the series with every push.

### What it costs

- To change HyperKit's code, one changes `build/src` and runs `series.py make`. A patch is harder to review than the file, and two branches that change the same file conflict inside a patch.
- A build needs the network or the cache.
- It gains a clear line between their code and ours, and an easy move to a newer HyperKit. That one has had no commits since 2022, so the second point is worth little.
