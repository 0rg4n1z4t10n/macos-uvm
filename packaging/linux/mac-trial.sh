#!/bin/bash
# mac-trial.sh PKGS PROGRAMS: what Linux built, tried on an Intel Mac on which a release's PKG is installed and checked: the PKG of linux-pkg.yml in the folder PKGS, uvm's Swift
# programs with their checks in PROGRAMS. Changes the installed uvm, so it is for a Mac that is thrown away afterwards. Goes on after a failure and always succeeds.
set -uo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd) pkgs=$1 programs=$2 work=$(mktemp -d) id=dev.uvm.macos-uvm
check() { if eval "$2" > "$work/said" 2>&1; then echo "PASS: $1"; else echo "FAIL: $1"; head -40 "$work/said"; fi; }
installed() { (cd / && pkgutil --only-files --files $id | sort | while read -r f; do stat -f '%N %Sp %u:%g' "$f"; done); }

if [ -d "$programs/bin" ]; then
  chmod +x "$programs"/bin/* "$programs"/checks/*.sh
  check "Swift from Linux starts" "'$programs/bin/uvm' --version"
  check "Swift from Linux answers like Apple's Foundation" "swiftc -swift-version 5 '$programs/checks/main.swift' -o '$work/real' && '$programs/checks/run.sh' '$work/real' > '$work/answers' && '$programs/checks/run.sh' '$programs/bin/swift-check' '$work/answers'"
  check "uvm from Linux has the same help" "diff <(uvm --help) <('$programs/bin/uvm' --help)"
fi

pkg=$(find "$pkgs" -name '*.pkg' | head -1)
if [ -n "$pkg" ]; then
  installed > "$work/before"
  check "Installer takes the PKG from Linux" "sudo installer -pkg '$pkg' -target /"
  check "its receipt" "pkgutil --pkg-info $id"
  check "the same files, modes and owners" "installed | diff '$work/before' -"
  check "signatures" "cd / && pkgutil --only-files --files $id | while read -r f; do ! file -b \"\$f\" | grep -q Mach-O || codesign --verify --strict \"\$f\" || exit 1; done"
  check "uvm starts" "uvm --version"
fi

if [ -d "$programs/bin" ]; then
  uvm=$(readlink -f "$(command -v uvm)") libexec=/$(cd / && pkgutil --only-files --files $id | grep '/uvm-agent$' | xargs dirname)
  sudo cp "$programs/bin/uvm" "$uvm" && sudo cp "$programs/bin/uvm-agent" "$programs/bin/uvm-vmm" "$libexec/"
  sudo codesign -f -s - --entitlements "$root/Resources/uvm.entitlements" "$uvm" && sudo codesign -f -s - "$libexec/uvm-agent" "$libexec/uvm-vmm"
  echo "The quick check with the PKG and the Swift programs from Linux:"
  cd "$root" && QUICK=1 scripts/test-recovery.sh 2>&1
fi
exit 0
