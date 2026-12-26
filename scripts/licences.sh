#!/bin/bash
# The licence texts the PKG installs, into DEST. VMM=1 adds the Intel VMM's (and FW_DIR/licenses, and GVPROXY_LICENCES,
# gvproxy's as vmm/net/gvproxy/build.sh writes them),
# RUNNER=1 Go's; STRICT=1 stops when a text that packaging/licenses/NOTICE.md names is missing.
set -euo pipefail
dest=$1
mkdir -p "$dest"
if [ "${VMM:-0}" = 1 ]; then
  cp vmm/hv/LICENSE.hyperkit "$dest/hyperkit.txt"
  python3 scripts/notices.py vmm/hv/src > "$dest/hyperkit-notices.txt"
  [ -d "${FW_DIR:-}/licenses" ] && cp "$FW_DIR"/licenses/* "$dest/"
  [ ! -s "${GVPROXY_LICENCES:-}" ] || cp "$GVPROXY_LICENCES" "$dest/gvisor-tap-vsock.txt"
fi
cp packaging/licenses/* "$dest/"
for dep in swift-argument-parser:LICENSE.txt swift-crypto:LICENSE.txt swift-asn1:LICENSE.txt Yams:LICENSE; do
  f=".build/checkouts/${dep%%:*}/${dep##*:}"
  [ -f "$f" ] && cp "$f" "$dest/${dep%%:*}.txt"
done
cp LICENSE "$dest/macos-uvm-LICENSE.txt"
for dep in swift-crypto swift-asn1; do cp ".build/checkouts/$dep/NOTICE.txt" "$dest/$dep-NOTICE.txt"; done
[ "${RUNNER:-0}" != 1 ] || cp "$(go env GOROOT)/LICENSE" "$dest/Go.txt"
chmod 644 "$dest"/*
missing=$(grep -oE '`[A-Za-z0-9-]+\.txt`' packaging/licenses/NOTICE.md | tr -d '`' | sort -u | while read -r f; do [ -s "$dest/$f" ] || echo "$f"; done | tr '\n' ' ')
[ -z "$missing" ] || [ "${STRICT:-0}" != 1 ] || { echo "licence texts that NOTICE.md names are missing: $missing" >&2; exit 1; }
