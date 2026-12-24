#!/bin/bash
# Builds kcprep_check: kcprep_check.sh XNU_SOURCE HV_DIR OUT
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
x=$1 hv=$2 sys=()
if [ "$(uname)" != Darwin ]; then
	d=$(mktemp -d)
	trap 'rm -r "$d"' EXIT
	mkdir -p "$d/mach/machine" "$d/architecture"
	touch "$d/mach/machine/thread_status.h" "$d/architecture/byte_order.h"
	echo "typedef int cpu_type_t, cpu_subtype_t, cpu_threadtype_t;" > "$d/mach/machine.h"
	printf '%s\n' "typedef int vm_prot_t;" "#define VM_PROT_READ 1" "#define VM_PROT_WRITE 2" "#define VM_PROT_EXECUTE 4" > "$d/mach/vm_prot.h"
	sys=("-I$d" -idirafter "$x/EXTERNAL_HEADERS")
fi
${CC:-clang} -g -O1 -Wall -Wextra -Wno-unused-function -Wno-sign-compare -Wno-macro-redefined -Wno-format -fsanitize=address,undefined -fno-sanitize=alignment "-I$hv/src/include" \
	${sys[@]+"${sys[@]}"} "-D__unused=__attribute__((unused))" -iquote "$x/osfmk/mach" "$here/kcprep_check.c" "$hv/src/lib/firmware/kcprep.c" -o "$3"
