#!/bin/bash
# Prints "full" when the changes since FROM touch the VMM, the base, the layer format or push and pull, so that a
# release gets the whole round trip (build, push, pull, run); otherwise "quick" (build, run, exec, stop).
# FROM defaults to the last release tag; with no tag, or one that isn't in the history, it prints "full".
#   round-trip-kind.sh --secure [FROM [TO]]   prints "yes" when the Mac check of --secure (test-secure.sh) should run:
#                                             the round trip is full, or files that --secure touches changed; else "no".
set -euo pipefail
secure=0
[ "${1:-}" = --secure ] && { secure=1; shift; }
from=${1:-$(git describe --tags --abbrev=0 --match 'v*' 2>/dev/null || true)}
to=${2:-HEAD}
if [ -z "$from" ] || ! git cat-file -e "$from^{commit}" 2>/dev/null; then
  [ $secure = 1 ] && echo yes || echo full; exit 0
fi
pattern='^(vmm/|tools/|examples/recovery/|scripts/(package|test-recovery|round-trip-kind)\.sh$|scripts/test-images/'
pattern+='|Sources/uvm/(RecoveryBase|RecoveryBuilder|DirectBootSession|VMMBackend|ImageCommands)\.swift$'
pattern+='|Sources/UVMCore/(DirectBoot|Manifest|OCI|PushPolicy|Registry|Store|Transfer|VMConfig|AppleRecovery)\.swift$|Package\.resolved$)'
secure_pattern='^(scripts/test-secure\.sh$|Sources/UVMCore/SecureBase\.swift$|Sources/uvm/(RunCommand|Main)\.swift$)'
files=$(git diff --name-only "$from" "$to")
if [ $secure = 1 ]; then
  if grep -Eq "$pattern|$secure_pattern" <<< "$files"; then echo yes; else echo no; fi
elif grep -Eq "$pattern" <<< "$files"; then echo full; else echo quick; fi
