#!/bin/bash
# layer.sh DIR: put the GitHub Actions runner layer for a Recovery VM in DIR, on a Mac (then made into a
# disk) or in the VM while `uvm build` runs (examples/runner-recovery/uvm.yaml). The VM mounts it at
# /Volumes/actions-runner and runs uvm-run.sh from it.
#   RUNNER_VERSION  actions/runner version, or latest (default)
#   GIT=clt         take git, gzip, bzip2, du and zip from this Mac (CI only: they are Apple's, so such a
#                   disk is never published); GIT=none (default in a VM) takes nothing of Apple's
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
dir=$1; mkdir -p "$dir"
ver=${RUNNER_VERSION:-latest}
api=${RUNNER_API:-https://api.github.com/repos/actions/runner/releases}
url=$api/latest; [ "$ver" = latest ] || url=$api/tags/v${ver#v}
json=$(curl -fsSL --retry 5 ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} "$url" | sed 's/\\u003c/</g; s/\\u003e/>/g') || json=
ver=$(printf '%s' "$json" | grep -o '"tag_name": *"[^"]*"' | head -n1 | sed 's/.*"v\{0,1\}\([^"]*\)"$/\1/') || true
sha=$(printf '%s' "$json" | grep -o 'BEGIN SHA osx-x64 -->[0-9a-f]\{64\}' | head -n1 | sed 's/.*-->//') || true
if [ -z "$ver" ] || [ -z "$sha" ]; then
  # GitHub's API refuses unauthenticated callers past 60 requests an hour per address, which shared CI Macs reach;
  # the release pages carry the same version and the archive's digest.
  web=https://github.com/actions/runner/releases
  ver=${RUNNER_VERSION:-latest}; ver=${ver#v}
  [ "$ver" != latest ] || ver=$(curl -fsSI --retry 5 "$web/latest" | tr -d '\r' | sed -n 's|^[Ll]ocation: .*/tag/v||p' | head -n1) || true
  sha=
  [ -z "$ver" ] || sha=$(curl -fsSL --retry 5 "$web/expanded_assets/v$ver" | tr '<' '\n' | awk -v n="actions-runner-osx-x64-$ver.tar.gz" '
    index($0, n) { f = 1 }
    f && /actions-runner-[a-z0-9-]*-[0-9.]*\.tar\.gz/ && !index($0, n) { exit }
    f && match($0, /sha256:[0-9a-f]+/) { print substr($0, RSTART + 7, RLENGTH - 7); exit }') || true
  printf '%s' "$sha" | grep -qE '^[0-9a-f]{64}$' || sha=
  [ -z "$sha" ] || echo "layer: runner $ver read from GitHub's release pages (the API refused)"
fi
[ -n "$ver" ] && [ -n "$sha" ] || { echo "layer: cannot read the runner release" >&2; exit 1; }
tgz=$(mktemp -d)/runner.tgz
curl -fsSL --retry 5 -o "$tgz" "https://github.com/actions/runner/releases/download/v$ver/actions-runner-osx-x64-$ver.tar.gz"
# Recovery has no openssl and its shasum lacks Perl's modules; uvm's own process 1 has a sha256 command in every VM.
sum=$( { /usr/local/uvm/uvm-init sha256 "$tgz" || openssl dgst -sha256 -r "$tgz" || shasum -a 256 "$tgz" || sha256sum "$tgz"; } 2> /dev/null | cut -c1-64)
printf '%s' "$sum" | grep -qE '^[0-9a-f]{64}$' || { echo "layer: no way to check the runner's SHA-256 here (uvm-init, openssl, shasum or sha256sum)" >&2; exit 1; }
[ "$sum" = "$sha" ] || { echo "layer: checksum mismatch" >&2; exit 1; }
echo "layer: checksum of the runner's archive checked"
rm -rf "$dir/actions-runner" "$dir/tools"; mkdir -p "$dir/actions-runner"
tar -xzf "$tgz" -C "$dir/actions-runner"; rm -f "$tgz"
echo "layer: actions runner $ver"
# The licence texts of what the layer redistributes: GitHub's runner, the .NET runtime it carries (at that runtime's
# version) and Node, which it bundles.
raw=https://raw.githubusercontent.com
net=$(grep -o '"runtimepack\.Microsoft\.NETCore\.App\.Runtime\.osx-x64/[0-9][0-9.]*' "$dir/actions-runner/bin/Runner.Listener.deps.json" | head -n1 | sed 's|.*/||')
[ -n "$net" ] || { echo "layer: cannot read the runner's .NET version" >&2; exit 1; }
rm -rf "$dir/licenses"; mkdir -p "$dir/licenses"
curl -fsSL --retry 5 -o "$dir/licenses/actions-runner.txt" "$raw/actions/runner/v$ver/LICENSE"
curl -fsSL --retry 5 -o "$dir/licenses/dotnet-runtime.txt" "$raw/dotnet/runtime/v$net/LICENSE.TXT"
curl -fsSL --retry 5 -o "$dir/licenses/dotnet-runtime-third-party-notices.txt" "$raw/dotnet/runtime/v$net/THIRD-PARTY-NOTICES.TXT"
node=$(ls -d "$dir"/actions-runner/externals/node*/ | tail -n1)
cp "$node/LICENSE" "$dir/licenses/node.txt"
echo "layer: licences of the runner $ver, .NET $net and $(basename "$node")"
[ -e /Library/Developer/CommandLineTools/usr/bin/git ] && git=${GIT:-clt} || git=${GIT:-none}
case $git in
  clt)
    clt=/Library/Developer/CommandLineTools/usr
    rm -rf "$dir/git"; mkdir -p "$dir/git/bin" "$dir/git/libexec" "$dir/git/share"
    ditto "$clt/bin/git" "$dir/git/bin/git"
    ditto "$clt/libexec/git-core" "$dir/git/libexec/git-core"
    ditto "$clt/share/git-core" "$dir/git/share/git-core"
    echo "layer: git $("$dir/git/bin/git" --version | awk '{print $3}') from the Command Line Tools" ;;
  none) ;;
esac

# Common tools that Recovery lacks and workflows expect. GIT=clt also takes
# these from this Mac (CI only, never published). sudo is a stand-in: the
# runner already runs as root.
mkdir -p "$dir/tools/bin"
if [ "$git" = clt ]; then
  for t in gzip gunzip zcat bzip2 bunzip2 du zip; do
    [ -e "/usr/bin/$t" ] && cp "/usr/bin/$t" "$dir/tools/bin/$t"
  done
fi
put() { local m=$1 to=$2; shift 2; local f; for f; do cp "$f" "$to/" && chmod "$m" "$to/${f##*/}"; done; }
put 755 "$dir/tools/bin" "$here/guest/sudo"
# Recovery's Perl lacks the modules /usr/bin/shasum needs; this one uses Node.
rm -f "$dir/tools/bin/shasum"
put 755 "$dir/tools/bin" "$here/guest/shasum"
put 644 "$dir/tools/bin" "$here/guest/shasum.js"
ln -sf shasum "$dir/tools/bin/sha256sum"; ln -sf shasum "$dir/tools/bin/sha1sum"
# The runner stays as GitHub ships it (live 019, 020). git and the tools come from Apple's own disks
# and are signed ad hoc. The VM boots with amfi_get_out_of_my_way=1; the runner's TLS needs trustd,
# trustd needs dirhelper, and .NET reads certificates with securityd (runner/recovery/README.md).
if [ "$git" = clt ]; then
  n=0
  while IFS= read -r -d '' f; do
    file -b "$f" | grep -q Mach-O || continue
    codesign -f -s - "$f" 2> /dev/null && n=$((n + 1))
  done < <(find "$dir/git" "$dir/tools" -type f -print0 2> /dev/null)
  echo "layer: $n programs and libraries signed ad hoc"
fi
printf '%s\n' securityd trustd bsd.dirhelper > "$dir/jobs"
mkdir -p "$dir/jobs.d"
put 644 "$dir" "$here/guest/uvm-layer.json"
put 644 "$dir/jobs.d" "$here/guest/jobs/com.github.uvm.runner-job.plist"
put 755 "$dir" "$here/guest/runner-env.sh" "$here/guest/run-job.sh" "$here/guest/uvm-run.sh" "$here/guest/job.sh" "$here/guest/services.sh"
! command -v du > /dev/null || du -sh "$dir" | awk '{print "layer: " $1}'
