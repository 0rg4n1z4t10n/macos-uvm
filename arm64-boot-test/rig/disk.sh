#!/bin/bash
# What the recovery disk holds: free space, the largest folders and the names that a first process of ours needs.
at=/tmp/uvm-look; mkdir -p $at
hdiutil attach -quiet -nobrowse -noverify -readonly -imagekey diskimage-class=CRawDiskImage -mountpoint $at "$1" || exit 1
df -k $at | tail -1; ls -la $at; ls $at/sbin $at/bin $at/usr/lib | head -80
du -xk -d 5 $at 2> /dev/null | sort -rn | head -45
for f in usr/lib/dyld usr/lib/libSystem.B.dylib System/Volumes/Data Volumes private/var System/Library/Templates/Data bin/sh bin/bash usr/bin/true usr/libexec/amfid; do ls -ld "$at/$f" 2>&1 | sed "s|$at||"; done
find $at -name "dyld_shared_cache*" -exec ls -la {} + | sed "s|$at||"
hdiutil detach -quiet $at
