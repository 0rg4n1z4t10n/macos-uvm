#!/bin/bash
# git finds its helpers through the variables that the small starter in bin sets, wherever the layer is mounted.
set -euo pipefail
cd "$UVM_DATA"
mkdir -p git bin lfs
tar -xf files/dugite-native-*.tar.gz -C git
unzip -q files/git-lfs-*.zip -d lfs
mv lfs/*/git-lfs git/libexec/git-core/git-lfs
mkdir -p licences; cp lfs/*/LICENSE* licences/git-lfs.txt 2> /dev/null || true
rm -rf files lfs git/libexec/git-core/git-credential-manager* git/libexec/git-core/*.dylib git/libexec/git-core/git-gui* git/libexec/git-core/gitk*
cat > bin/git <<'SH'
#!/bin/bash
root=/Volumes/git/git
[ -d "$root" ] || root=$(cd "$(dirname "$0")/../git" && pwd)
export GIT_EXEC_PATH=$root/libexec/git-core GIT_TEMPLATE_DIR=$root/share/git-core/templates GIT_CONFIG_SYSTEM=${GIT_CONFIG_SYSTEM:-$root/etc/gitconfig} GIT_SSL_CAINFO=${GIT_SSL_CAINFO:-/etc/ssl/cert.pem}
exec "$root/bin/git" "$@"
SH
cat > bin/git-lfs <<'SH'
#!/bin/bash
exec "$(dirname "$0")/git" lfs "$@"
SH
chmod 755 bin/*
