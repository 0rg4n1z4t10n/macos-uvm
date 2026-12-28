#!/bin/bash
# What shorten.c calls LIST_CODE: a checksum of all that decides what stays in the kernel's list of drivers.
set -euo pipefail
cd "$(dirname "$0")"
cat shorten.c shorten.h ../../vmm/hv/src/lib/firmware/kctrim.c ../../vmm/hv/src/include/xhyve/firmware/kctrim.h | cksum | tr ' ' -
