#!/bin/bash
# Can this Mac do what the live sessions do? Prints the host's facts, then boots
# macOS 15 recovery in uvm-vmm twice and prints trial.sh's rows.
# Needs OUT and GITHUB_WORKSPACE as in a live session.
set -uo pipefail
root=$GITHUB_WORKSPACE; mkdir -p "$OUT/log" "$OUT/vm"; cd "$OUT"
echo "HOST $(sw_vers -productVersion) $(sw_vers -buildVersion), $(sysctl -n hw.model), $(sysctl -n machdep.cpu.brand_string)"
echo "HOST $(sysctl -n hw.ncpu) CPUs, $(($(sysctl -n hw.memsize) >> 30)) GB, Hypervisor.framework $(sysctl -n kern.hv_support), $(df -g / | awk 'END {print $4}') GB free, $(csrutil status)"
"$root/vmm/ci/get-bins.sh" || exit 1
export FW=$OUT/bins OSXKVM=$OUT/bins/oc BOOT_TIMEOUT=150
git init -q osx-kvm
git -C osx-kvm fetch -q --depth 1 https://github.com/kholia/OSX-KVM.git "$OSXKVM_COMMIT" && git -C osx-kvm checkout -q FETCH_HEAD
if ! [ -f vm/BaseSystem.cdr ]; then
  python3 osx-kvm/fetch-macOS-v2.py -s sequoia -o "$PWD/rec" > fetch.txt || echo "fetch exit $?"
  ls -l rec; dmg=$(ls rec/*.dmg | head -1)
  hdiutil convert "$dmg" -format UDTO -o vm/BaseSystem || { tail -5 fetch.txt; hdiutil imageinfo "$dmg" | head -20; exit 1; }
fi
echo "HOST set up done after $SECONDS s"
for tag in a b; do
  SECONDS=0; "$root/vmm/ci/trial.sh" "$tag"; rc=$?
  echo "TRIAL $tag exit $rc after $SECONDS s"
  [ -s vm/serial.log ] || tail -30 vm/vm-up.out vm/vmm.err
done
"$root/vmm/ci/vmsh.py" 'sw_vers; uname -a'
"$root/vmm/ci/vm-down.sh"
