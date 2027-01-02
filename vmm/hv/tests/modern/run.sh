#!/bin/bash
# run.sh [plain|asan|tsan]...   builds and runs the tests of Apple silicon's devices on Linux (all three by default)
# run.sh macos                  only compiles them for macOS, with zig
set -euo pipefail
cd "$(dirname "$0")"
out=${OUT:-$(mktemp -d)}
[ $# -gt 0 ] || set -- plain asan tsan
. ../../src/modern/devices.sh
flags=(-std=gnu11 -D_GNU_SOURCE -g -Wall -Wextra -Wno-unused-parameter -Wno-sign-compare -Wno-missing-field-initializers -I. -I.. "${device_flags[@]}")
export ASAN_OPTIONS=detect_leaks=0 UBSAN_OPTIONS=print_stacktrace=1 TSAN_OPTIONS=halt_on_error=1

run() {
    echo "== $variant: $*"
    env "$@" > "$out/log" 2>&1 || { tail -60 "$out/log"; exit 1; }
    if [ -n "${VERBOSE:-}" ]; then cat "$out/log"; else tail -1 "$out/log"; fi
}

for variant in "$@"; do
    case $variant in
        plain) san=(-O2); scale=1 ;;
        asan) san=(-O1 -fsanitize=address,undefined -fno-sanitize-recover=undefined -fno-sanitize=alignment); scale=4 ;;
        # gcc warns that its thread sanitizer ignores fences.
        tsan) san=(-O1 -fsanitize=thread -Wno-tsan); scale=8 ;;
        macos)
            for target in aarch64-macos.15.0 x86_64-macos.15.0; do
                python3 -m ziglang cc -target $target -Werror "${flags[@]}" -O2 -shared -o "$out/$target.dylib" "${devices[@]}"
                echo "== $target compiles"
            done
            continue ;;
        *) echo "unknown variant $variant" >&2; exit 2 ;;
    esac
    ${CC:-gcc} "${flags[@]}" "${san[@]}" "${devices[@]}" testvm.c test_pci.c -o "$out/pci-$variant" -lpthread
    ${CC:-gcc} "${flags[@]}" "${san[@]}" "${devices[@]}" testvm.c ../guest_vsock.c ../test_vsock.c -o "$out/vsock-$variant" -lpthread -lm
    ${CC:-gcc} "${flags[@]}" "${san[@]}" "${devices[@]}" testvm.c test_devices.c -o "$out/devices-$variant" -lpthread
    ${CC:-gcc} "${flags[@]}" "${san[@]}" "$hv/src/modern/screen.c" test_screen.c -o "$out/screen-$variant" -lpthread
    run "$out/screen-$variant"
    run "$out/devices-$variant"
    run UVM_PCI_MSIX=0 UVM_VMM_READ_NOW=0 "$out/devices-$variant"
    run "$out/pci-$variant"
    run TEST_LINE=1 "$out/pci-$variant"
    run TEST_LINE=1 "$out/devices-$variant"
    run TEST_LINE=1 TEST_IRQ=line TEST_SCALE=$scale "$out/vsock-$variant"
    run UVM_PCI_MSIX=0 UVM_PCI_BRIDGE=1 UVM_PCI_LOG=1 "$out/pci-$variant"
    run UVM_PCI_MSI=0 "$out/pci-$variant"
    run UVM_PCI_MSI=4 UVM_PCI_INDIRECT=1 "$out/pci-$variant"
    run TEST_SCALE=$scale UVM_PCI_MSI=0 "$out/vsock-$variant"
    run TEST_SCALE=$scale UVM_PCI_MSIX=0 TEST_IRQ=msi "$out/vsock-$variant"
    run TEST_SCALE=$scale UVM_PCI_MSI=4 UVM_PCI_INDIRECT=1 TEST_IRQ=msi "$out/vsock-$variant"
done
