# All of a macOS as a base

Patches for uvm, on top of `compat/uvm-patches` and `compat/toggles/patch`: `from: macos:15.8.5` and `from: macos:15.8.5/small`. What it is, what it costs and how it is checked: [docs/full-macos.md](../../../docs/full-macos.md).

1. `hostfs` and `base-spec.sh` take a macOS that was unpacked without root: a list has its files' modes, owners and flags.
2. `UVMCore/WholeMacOS.swift` reads all files out of Apple's whole update, in ranges, several archives at once.
3. The manifest's `macos:VERSION`, the base kept in uvm's cache, and what an image of it says when it is pushed and pulled.
4. to 6. One SHA-256 of all of a macOS, those of the first and the last build of each release, and archives that the update's zip holds deflated.
7. `hostfs` keeps names with accents, kana and Chinese characters. This one is for `from: host` too: Apple's Japanese fonts were missing there. A base's `system` hash changes with it, so images built `from: host` by an older uvm have to be built again.

Tested on Linux (`.github/workflows/compat-uvm.yml`, `compat-whole.yml`). Not yet on a Mac: `compat/whole/mac-trial.sh`.
