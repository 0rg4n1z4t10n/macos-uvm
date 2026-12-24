#!/bin/bash
# Usage: compile.sh XNU [AvailabilityVersions source] [output directory]
# Compiles the shims and the XNU files that share their types, for RELEASE and DEVELOPMENT.
# The headers that MIG would generate are empty here.
set -e
here=$(cd "$(dirname "$0")" && pwd)
xnu=${1:?the XNU source}
av=${2:?the AvailabilityVersions source}
out=${3:-$(mktemp -d)}
gen=$out/gen
mkdir -p "$gen"
: > "$gen/meta_features.h"
(cd "$out" && "$av/availability" --preprocess "$av/templates/AvailabilityVersions.h" "$gen/AvailabilityVersions.h") 2>/dev/null ||
	echo "AvailabilityVersions.h not generated" >&2

mkdir -p "$gen/mach"
for h in $(sed -n 's,^#include <mach/\(.*\)>.*,\1,p' "$xnu/osfmk/mach/mach_interface.h"); do
	[ -e "$xnu/osfmk/mach/$h" ] || : > "$gen/mach/$h"
done

incs=(-I"$gen" -I"$here/../include")
for d in bsd osfmk libkern iokit pexpert security san libkdd libsa; do
	incs+=(-I"$xnu/$d")
done
incs+=(-I"$xnu/osfmk/libsa" -I"$xnu/EXTERNAL_HEADERS")

status=0
for config in RELEASE DEVELOPMENT; do
	mapfile -t defs < <(python3 -I "$here/config_defines.py" "$xnu" $config)
	mkdir -p "$out/$config"
	for opt in $(sed -n 's,^OPTIONS/\([a-z0-9_]*\).*,\1,p' "$xnu"/{osfmk,bsd,libkern,iokit,security,pexpert}/conf/files | sort -u); do
		upper=$(echo "$opt" | tr a-z A-Z)
		value=0
		printf '%s\n' "${defs[@]}" | grep -q "^-D$upper=" && value=1
		printf '#ifndef %s\n#define %s %d\n#endif\n' "$upper" "$upper" $value > "$out/$config/$opt.h"
	done
	for f in shim/uvm_crypto:MACH shim/uvm_prng:MACH shim/uvm_pthread:BSD shim/uvm_trust:BSD \
	    bsd/kern/kern_trustcache:BSD bsd/kern/kern_codesigning:BSD bsd/kern/code_signing/xnu:BSD \
	    libkern/amfi/amfi:LIBKERN libkern/img4/interface:LIBKERN libkern/coretrust/coretrust:LIBKERN \
	    libkern/crypto/register_crypto:LIBKERN osfmk/prng/prng_random:MACH; do
		path=${f%:*} side=${f#*:}
		src=${path##*/} file=$xnu/$path.c
		[ "${path%%/*}" = shim ] && file=$here/../$src.c
		if clang -target x86_64-apple-macos15 -mkernel -msoft-float -nostdinc -isystem "$(clang -print-resource-dir)/include" -std=gnu11 -O2 \
		    -fno-builtin -fno-common -ftrivial-auto-var-init=zero -fsigned-bitfields -fblocks \
		    -Wall -Wextra -Wno-unused-parameter -Wno-unknown-warning-option -Wno-unknown-pragmas \
		    -DAPPLE -DKERNEL -DKERNEL_PRIVATE -DXNU_KERNEL_PRIVATE -DPRIVATE -D__MACHO__=1 \
		    -Dvolatile=__volatile -DXNU_KERN_EVENT_DATA_IS_VLA -DXNU_PLATFORM_MacOSX -DXNU_TARGET_OS_OSX \
		    -Dx86_64 -DX86_64 -D__X86_64__ -DLP64 -DPAGE_SIZE_FIXED -DMACH_KERNEL \
		    -DCURRENT_MACHINE_CONFIG_LC=none '-D__builtin_xnu_types_compatible(a,b)=1' '-D__builtin_xnu_type_summary(t)=0' '-D__builtin_xnu_type_signature(t)=""' -D${side}_KERNEL_PRIVATE \
		    "${defs[@]}" -I"$out/$config" "${incs[@]}" \
		    -c "$file" -o "$out/$config/$src.o" 2> "$out/$config/$src.log"; then
			echo "$config $src: ok, $(grep -c warning: "$out/$config/$src.log" || true) warnings"
		else
			echo "$config $src: FAILED"
			grep -m5 error: "$out/$config/$src.log"
			status=1
		fi
	done
done
exit $status
