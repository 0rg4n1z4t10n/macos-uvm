The patch that makes `uvm-start`, `direct-boot.sh`, `mkbase.sh`, `hostbase.sh` and `base-spec.sh` read the list, for `claude/project-thread-zzi2w0` at 173a1e84da22d0081466138dc2a3371312bcb4dc. **Not finished:**

- `toggles.tsv` in it comes from 90 of 192 builds and lacks 10.8.5 and 15.8.5, so `vmm/toggles/test_start.sh`, `vmm/hostbase/test_recipe.sh` and `vmm/bench/test.sh` can't pass yet.
  Put the finished `toggles.{tsv,h,awk}` in its place and run the three.
- Whoever packs `uvm-start` and `direct-boot.sh` (the uvm tool) has to put `toggles.tsv` and `toggles.awk` beside them, like `kexts.txt`.
