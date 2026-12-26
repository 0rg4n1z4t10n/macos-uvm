# KDK 15.8.3 (24H241, Dortania's copy, the owner's yes): check Apple's signature, then take the release kernel's
# full symbol table (static variables too) to read kernel state while kcboot idles. Nothing from it leaves the runner.
cd "$OUT"
mkdir -p kdk && cd kdk
[ -f kdk.dmg ] || curl -sSL --retry 3 -o kdk.dmg https://github.com/dortania/KdkSupportPkg/releases/download/24H241/Kernel_Debug_Kit_15.8.3_build_24H241.dmg
ls -la kdk.dmg
mnt=$(hdiutil attach -nobrowse -readonly kdk.dmg | awk -F'\t' 'END {print $NF}'); echo "mounted at $mnt"
pkg=$(ls "$mnt"/*.pkg | head -1); echo "$pkg"
pkgutil --check-signature "$pkg" | head -8
if pkgutil --check-signature "$pkg" | grep -q "Apple Inc"; then
  rm -rf x && pkgutil --expand-full "$pkg" x > /dev/null
  k=$(find x -path "*System/Library/Kernels/kernel" -type f | head -1); echo "kernel: $k"
  dwarfdump --uuid "$k" 2>/dev/null || otool -l "$k" | grep -A2 LC_UUID
  nm "$k" > ../kernel.syms; wc -l ../kernel.syms
  grep -E " (_max_cpus_initialized|_startup_phase|_machine_info|_max_cpus_lock|_commpage_populate|_vm_commpage_init|_kernel_bootstrap_thread|_cpu_number_from_lapic)$" ../kernel.syms
else
  echo "not signed by Apple: stopping"
fi
hdiutil detach "$mnt" > /dev/null
