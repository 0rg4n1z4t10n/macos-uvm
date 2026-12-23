#!/bin/bash
# Report what this Intel macOS runner offers for running our own VMM.
set -u
here=$(cd "$(dirname "$0")" && pwd)
to() { perl -e 'alarm shift; exec @ARGV' "$@"; }  # run with a time limit
sec_host() {
  echo "== host"; sw_vers; uname -a
  sysctl -n hw.model machdep.cpu.brand_string hw.ncpu hw.memsize kern.hv_support 2>&1
  echo "features: $(sysctl -n machdep.cpu.features)"
  echo "leaf7: $(sysctl -n machdep.cpu.leaf7_features 2>/dev/null)"
  system_profiler SPHardwareDataType | sed -n '/Model/,/Memory/p'
  ioreg -l | grep -m3 -E '"(manufacturer|product-name|board-id)"' || true
  df -h / /System/Volumes/Data
}
sec_hypervisorframework() {
  echo "== Hypervisor.framework"
  cd "$(mktemp -d)"
  clang -O2 -o vmxcap "$here/../tools/vmxcap.c" -framework Hypervisor
  codesign -f -s - --entitlements "$here/../tools/hv.entitlements" vmxcap
  to 60 ./vmxcap; to 60 ./vmxcap | grep -E 'hv_|per exit'
}
sec_smc() {
  echo "== SMC"
  clang -O2 -o smc-osk "$here/../tools/smc-osk.c" -framework IOKit && ./smc-osk "$PWD/osk.bin"; rm -f osk.bin
}
sec_recovery() {
  echo "== recovery volume"
  diskutil list | grep -iE 'recovery|apfs' || true
  dev=$(diskutil list | awk '/Recovery/ {print $NF; exit}')
  if [ -n "$dev" ] && sudo perl -e 'alarm shift; exec @ARGV' 60 diskutil mount "$dev" >/dev/null 2>&1; then
    mp=$(diskutil info "$dev" | awk -F': *' '/Mount Point/ {print $2}')
    find "$mp" -maxdepth 3 \( -name 'BaseSystem.dmg' -o -name '*.chunklist' -o -name 'boot.efi' \) -exec ls -l {} \;
  else echo "no mountable Recovery volume"; fi
}
sec_virtualizationframework() {
  echo "== Virtualization.framework files (EFI ROMs etc.)"
  find /System/Library/Frameworks/Virtualization.framework -maxdepth 6 \( -iname '*rom*' -o -iname '*efi*' -o -iname '*.fd' -o -iname '*.bin' -o -iname '*.img' \) -exec ls -l {} \; 2>/dev/null | head -20
}
sec_installed() {
  echo "== installed hypervisors"
  for c in qemu-system-x86_64 VBoxManage vmrun prlctl utmctl; do printf '%-20s %s\n' "$c" "$(command -v $c || echo -)"; done
  ls /Applications | grep -iE 'vmware|virtualbox|parallels|utm' || echo "none in /Applications"
}
sec_full() {
  echo "== full installers offered"
  to 120 softwareupdate --list-full-installers 2>&1 | head -12

}

# One section per CI step (each with its own time limit), or all of them.
for s in ${1:-host hypervisorframework smc recovery virtualizationframework installed full}; do "sec_$s"; done
