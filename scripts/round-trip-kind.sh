#!/bin/bash
# Prints "full" when the changes since FROM touch the VMM, the base, the layer format or push and pull, so that a
# release gets the whole round trip (build, push, pull, run); otherwise "quick" (build, run, exec, stop).
# FROM defaults to the last release tag; with no tag, or one that isn't in the history, it prints "full".
set -euo pipefail
from=${1:-$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null || true)}
to=${2:-HEAD}
if [ -z "$from" ] || ! git cat-file -e "$from^{commit}" 2>/dev/null; then echo full; exit 0; fi
pattern='^(vmm/|tools/|examples/recovery/|scripts/(package|test-recovery|round-trip-kind)\.sh$|scripts/test-images/'
pattern+='|Sources/uvm/(RecoveryBase|RecoveryBuilder|DirectBootSession|VMMBackend|ImageCommands)\.swift$'
pattern+='|Sources/UVMCore/(DirectBoot|Manifest|OCI|PushPolicy|Registry|Store|Transfer|VMConfig|AppleRecovery)\.swift$|Package\.resolved$)'
if git diff --name-only "$from" "$to" | grep -Eq "$pattern"; then echo full; else echo quick; fi
