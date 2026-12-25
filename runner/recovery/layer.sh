#!/bin/bash
# layer.sh DIR: put the GitHub Actions runner layer for a Recovery VM in DIR,
# to be made into its own disk. Recovery stays as it is; the VM mounts this
# disk at /Volumes/<name> and runs run-job.sh from it.
#   RUNNER_VERSION  actions/runner version, or latest (default)
#   GIT=clt         take git from this Mac's Command Line Tools (CI only: it is
#                   Apple's, so such a disk is never published); GIT=none skips git
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
dir=$1; mkdir -p "$dir"
ver=${RUNNER_VERSION:-latest}
api=https://api.github.com/repos/actions/runner/releases
url=$api/latest; [ "$ver" = latest ] || url=$api/tags/v${ver#v}
json=$(curl -fsSL --retry 5 ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} "$url" | sed 's/\\u003c/</g; s/\\u003e/>/g')
ver=$(printf '%s' "$json" | grep -o '"tag_name": *"[^"]*"' | head -n1 | sed 's/.*"v\{0,1\}\([^"]*\)"$/\1/')
sha=$(printf '%s' "$json" | grep -o 'BEGIN SHA osx-x64 -->[0-9a-f]\{64\}' | head -n1 | sed 's/.*-->//')
[ -n "$ver" ] && [ -n "$sha" ] || { echo "layer: cannot read the runner release" >&2; exit 1; }
tgz=$(mktemp -d)/runner.tgz
curl -fsSL --retry 5 -o "$tgz" "https://github.com/actions/runner/releases/download/v$ver/actions-runner-osx-x64-$ver.tar.gz"
echo "$sha  $tgz" | shasum -a 256 -c - > /dev/null || { echo "layer: checksum mismatch" >&2; exit 1; }
rm -rf "$dir/actions-runner" "$dir/tools"; mkdir -p "$dir/actions-runner"
tar -xzf "$tgz" -C "$dir/actions-runner"; rm -f "$tgz"
echo "layer: actions runner $ver"


case ${GIT:-clt} in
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
if [ "${GIT:-clt}" = clt ]; then
  for t in gzip gunzip zcat bzip2 bunzip2 du zip; do
    [ -e "/usr/bin/$t" ] && cp "/usr/bin/$t" "$dir/tools/bin/$t"
  done
fi
install -m 755 "$here/guest/sudo" "$dir/tools/bin/sudo"
# Recovery's Perl lacks the modules /usr/bin/shasum needs; this one uses Node.
rm -f "$dir/tools/bin/shasum"
install -m 755 "$here/guest/shasum" "$dir/tools/bin/shasum"
install -m 644 "$here/guest/shasum.js" "$dir/tools/bin/shasum.js"
ln -sf shasum "$dir/tools/bin/sha256sum"; ln -sf shasum "$dir/tools/bin/sha1sum"
# Addresses for GitHub's hosts, resolved on this host, for VMs without name
# lookups yet (net-dns.sh puts them in /etc/hosts).
: > "$dir/hosts"
for h in github.com api.github.com codeload.github.com objects.githubusercontent.com raw.githubusercontent.com \
         pipelines.actions.githubusercontent.com results-receiver.actions.githubusercontent.com \
         broker.actions.githubusercontent.com pkg.actions.githubusercontent.com ghcr.io; do
  a=$(dscacheutil -q host -a name "$h" 2>/dev/null | awk '/^ip_address:/ {print $2; exit}')
  [ -n "$a" ] && echo "$a $h" >> "$dir/hosts"
done
echo "layer: $(wc -l < "$dir/hosts" | tr -d ' ') host addresses"
# The runner stays as GitHub ships it (live 019, 020). git and the tools come from Apple's own disks
# and are signed ad hoc. The VM boots with amfi_get_out_of_my_way=1; the runner's TLS needs trustd,
# trustd needs dirhelper, and .NET reads certificates with securityd (runner/recovery/README.md).
n=0
while IFS= read -r -d '' f; do
  file -b "$f" | grep -q Mach-O || continue
  codesign -f -s - "$f" 2> /dev/null && n=$((n + 1))
done < <(find "$dir/git" "$dir/tools" -type f -print0 2> /dev/null)
echo "layer: $n programs and libraries signed ad hoc"
printf '%s\n' securityd trustd bsd.dirhelper > "$dir/jobs"
mkdir -p "$dir/jobs.d"
install -m 644 "$here/guest/uvm-layer.json" "$dir/"
install -m 644 "$here/guest/jobs/com.github.uvm.runner-job.plist" "$dir/jobs.d/"
install -m 755 "$here/guest/runner-env.sh" "$here/guest/run-job.sh" "$here/guest/uvm-run.sh" "$here/guest/job.sh" "$here/guest/services.sh" "$here/guest/net-dns.sh" "$dir/"
du -sh "$dir" | awk '{print "layer: " $1}'
