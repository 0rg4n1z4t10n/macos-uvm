Patches that make `uvm-start`, `direct-boot.sh`, `mkbase.sh`, `hostbase.sh` and `base-spec.sh` read the list, for `compat/uvm-ref` with `compat/uvm-patches` applied.
0002 lets `UVM_VMM_FRESH_PANIC` find its place from macOS 12.4 to 26.

- `vmm/toggles/test_start.sh` starts a stand-in for the VMM through `uvm-start` and through `direct-boot.sh` for each version and compares what it was called with.
- `scripts/package.sh` puts `toggles.tsv` and `toggles.awk` beside `uvm-start`.
