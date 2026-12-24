#!/bin/bash
# Make a boot kernel collection for the VM: KERNEL plus the kexts named in SET
# (one bundle id per line, dependencies included) from the Kernel Debug Kit.
# Usage: KDKROOT=... mkkc.sh KERNEL SET OUT.kc
set -euo pipefail
kernel=$1 set=$2 out=$3
args=(); while IFS= read -r b; do b=${b%%#*}; b=${b// /}; [ -n "$b" ] && args+=(-b "$b"); done < "$set"
rm -f "$out"
kmutil create -v -V release --no-variant-extension -a x86_64 -n boot -s "${STRIP:-none}" --kdk "$KDKROOT" -k "$kernel" \
  --elide-identifier com.apple.ExclaveKextClient ${COMPRESS:+--compress} -B "$out" -x "${args[@]}"
ls -la "$out"
