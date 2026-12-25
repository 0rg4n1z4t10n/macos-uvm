# Sourced by live scripts in place of trace.sh: the same from the VMM branch's tree with uvm-mem.patch, as it would be merged. BASE is the commit the patch is made for.
BASE=e9200e2f591b54b5ea50c28f6d00329739ffe274
product=$OUT/product
if [ ! -f "$product/.patched" ]; then
  rm -rf "$product"; git -C "$GITHUB_WORKSPACE" worktree prune
  git -C "$GITHUB_WORKSPACE" fetch -q --depth 1 origin "$BASE" && git -C "$GITHUB_WORKSPACE" worktree add -q --detach "$product" "$BASE" &&
    git -C "$product" apply "$GITHUB_WORKSPACE/vmm/kernel/uvm-mem.patch" && touch "$product/.patched" || { echo "no product tree"; exit 1; }
fi
cp "$GITHUB_WORKSPACE/vmm/kernel/trace.sh" "$product/vmm/kernel/"; mkdir -p "$product/vmm/hostbase/build"; touch "$product/vmm/hostbase/build/no-sums"
export GITHUB_WORKSPACE=$product
. "$product/vmm/kernel/trace.sh"
