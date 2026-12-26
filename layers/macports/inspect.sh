#!/bin/bash
# On Linux: when does MacPorts take a ready-made package?
cd "$1/local/share/macports/Tcl" 2> /dev/null || cd "$(dirname "$(find "$1/local" -name 'portarchivefetch.tcl' | head -1)")/.." || exit
sed -n '/^proc portarchivefetch::filter_sites/,/^}/p' port1.0/portarchivefetch.tcl
grep -rn "usable archive sites" . | head
sed -n '/^proc archiveTypeIsSupported/,/^}/p; /^proc findBinary/,/^}/p; /^proc binaryInPath/,/^}/p' port1.0/*.tcl macports1.0/*.tcl
grep -n "binpath\|archive_sites" macports1.0/macports.tcl | head -40
cat "$1/local/etc/macports/archive_sites.conf" "$1/local/etc/macports/macports.conf.default" 2> /dev/null | grep -v "^#" | grep .
