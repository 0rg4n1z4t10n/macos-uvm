#!/bin/bash
# branch.sh BUILT RUN: puts the m1n1 files that run RUN has built, from the folder BUILT, on the branch m1n1-builds, with their licences and sources. Nothing else belongs there.
set -euo pipefail
built=$(cd "$1" && pwd) run=$2 to=$(mktemp -d) t=$(mktemp -d)
repo=https://github.com/AsahiLinux/m1n1
rows=
while read -r tag commit sum; do
  file=m1n1-$tag.bin; mkdir "$to/$tag"
  echo "$sum  $built/$file" | sha256sum -c --quiet
  cp "$built/$file" "$to/$tag/"
  git clone -q -c advice.detachedHead=false --depth 1 --branch "$tag" --recurse-submodules --shallow-submodules $repo.git "$t/m1n1-$tag"
  [ "$(git -C "$t/m1n1-$tag" rev-parse HEAD)" = "$commit" ]
  find "$t/m1n1-$tag" -name .git -prune -exec rm -rf {} +
  cp "$t/m1n1-$tag"/LICENSE* "$to/$tag/"
  if [ -d "$t/m1n1-$tag/3rdparty_licenses" ]; then cp -r "$t/m1n1-$tag/3rdparty_licenses" "$to/$tag/"; fi
  tar -C "$t" --sort=name --owner=0 --group=0 --numeric-owner --mtime=@0 -cJf "$to/$tag/m1n1-$tag-source.tar.xz" "m1n1-$tag"
  rows+="| $tag/$file | [$commit]($repo/tree/$commit) | $sum |"$'\n'
done <<'T'
v2.0.1 5e3a756398bfe50189a1018ff2b876d61d395c08 837291b14627502b973c95eb49dce5e76d61f11d2ff6f1707573219e4aa9c931
v1.9.9 809541515659bf4e504807fd72bc0a539be5eee7 b5968efd5e5fad5d6e0454072fc0addfced73b78c660eea286d08cf38cdf95ee
T
cat > "$to/README.md" <<R
# m1n1, built unchanged

Two builds of [m1n1]($repo), Asahi Linux' boot loader for Apple silicon, for tests of macos-uvm. This branch holds nothing else and is never merged.
m1n1 is the work of the Asahi Linux contributors, who have nothing to do with these builds.

| File | Asahi's source | SHA-256 |
|---|---|---|
$rows
**Built** on GitHub's Ubuntu runner by [this run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/$run), without any change to the source: \`git clone --recurse-submodules\` of the tag,
then \`make\`, with gcc-aarch64-linux-gnu and Rust's target aarch64-unknown-none-softfloat (\`compat/arm64/m1n1/build.sh\` on the branch claude/project-thread-yqp5jv). The file is \`build/m1n1.bin\`.

**Licences:** from 2.0.0 on m1n1 is under the GNU GPL, version 2 or later; earlier versions are under the MIT licence, some of their files under the GPL. Each folder has the licences that came with its version, and the whole
source of that version with its submodules, so that you can build the same file yourself. The Apache licence of macos-uvm doesn't apply to this branch.
R
cd "$to"; git init -q -b m1n1-builds; git add -A; git ls-files -s | awk '{print $4}' | head -60; du -sh --exclude=.git .
git -c user.name=Claude -c user.email=noreply@anthropic.com commit -qm "m1n1 v2.0.1 and v1.9.9, built unchanged, with licences and sources [skip ci]

Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>"
git rev-parse HEAD
echo "$to" > /tmp/m1n1-branch
