Patches that make `uvm-start`, `direct-boot.sh`, `mkbase.sh`, `hostbase.sh` and `base-spec.sh` read the list, for `compat/uvm-ref` with `compat/uvm-patches` applied.
0002 lets `UVM_VMM_FRESH_PANIC` find its place from macOS 12.4 to 26.
0003 is the host files thread's change for macOS 26 (macos-26.patch), only what the VMM's loader and its test need; leave it out where that patch is already in.

- `vmm/toggles/test_start.sh` starts a stand-in for the VMM through `uvm-start` and through `direct-boot.sh` for each version and compares what it was called with.
- `scripts/package.sh` puts `toggles.tsv` and `toggles.awk` beside `uvm-start`.
