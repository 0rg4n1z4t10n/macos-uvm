#!/bin/bash
# stubs.sh DIR: text files that tell the linker which of Apple's libraries exist and where. They hold names only, written by hand.
set -euo pipefail
mkdir -p "$1"; cd "$1"
stub() { # FILE INSTALL_NAME [SYMBOL...]
  local file=$1 name=$2; shift 2
  mkdir -p "$(dirname "$file")"
  printf '%s\n' '--- !tapi-tbd' 'tbd-version: 4' 'targets: [ x86_64-macos, arm64-macos ]' "install-name: '$name'" 'exports:' \
    '  - targets: [ x86_64-macos, arm64-macos ]' "    symbols: [ $(printf '%s, ' "${@:-_uvm_stub_$(basename "$file" .tbd | tr -c 'a-zA-Z0-9\n' _)}" | sed 's/, $//') ]" '...' > "$file"
}
stub libiconv.tbd /usr/lib/libiconv.2.dylib _iconv _iconv_close _iconv_open _iconvctl _libiconv _libiconv_close _libiconv_open _libiconvctl
stub libresolv.tbd /usr/lib/libresolv.9.dylib
stub libobjc.tbd /usr/lib/libobjc.A.dylib
stub libz.tbd /usr/lib/libz.1.dylib
stub libbsm.tbd /usr/lib/libbsm.0.dylib
stub libncurses.tbd /usr/lib/libncurses.5.4.dylib
stub libcurses.tbd /usr/lib/libncurses.5.4.dylib
stub libxml2.tbd /usr/lib/libxml2.2.dylib
stub libsqlite3.tbd /usr/lib/libsqlite3.dylib
stub libexpat.tbd /usr/lib/libexpat.1.dylib
stub libbz2.tbd /usr/lib/libbz2.1.0.dylib
stub libpam.tbd /usr/lib/libpam.2.dylib
stub libcurl.tbd /usr/lib/libcurl.4.dylib
stub libicucore.tbd /usr/lib/libicucore.A.dylib
stub libedit.tbd /usr/lib/libedit.3.dylib
for f in CoreFoundation:A Security:A SystemConfiguration:A CoreServices:A IOKit:A ApplicationServices:A CFNetwork:A Carbon:A Cocoa:A Foundation:C AppKit:C CoreGraphics:A CoreText:A Accelerate:A DiskArbitration:A Kerberos:A; do
  stub "${f%:*}.framework/${f%:*}.tbd" "/System/Library/Frameworks/${f%:*}.framework/Versions/${f#*:}/${f%:*}"
done
