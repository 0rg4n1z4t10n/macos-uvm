#!/bin/bash
# runtimedisk.sh: the device (/dev/rdiskN: the VMM reads the size of that kind only) this Mac has the iOS 18.5 runtime on.
mounted() { mount | awk '/Volumes\/iOS_22F77/ {print $1}'; }
[ -n "$(mounted)" ] || xcrun simctl runtime list > /dev/null
for _ in $(seq 90); do [ -n "$(mounted)" ] && break; sleep 2; done
echo "/dev/r$(diskutil info "$(mounted)" | awk '/APFS Physical Store:/ {print $NF}' | sed 's/s[0-9]*$//')"
