#!/bin/bash
# pack.sh OUT: on Linux, everything that tests/tests.sh needs on a Mac, and nothing else, in OUT: no file of Apple's and no key in it.
# Needs what GitHub's ubuntu-latest has: clang, LLVM's tools, Go, python3, docker. It gets zig 0.17.1, whose engine is the one that was tested, from PyPI and Apple's linker from conda-forge into TOOLS (a temporary folder), unless
# CCTOOLS, a folder with bin/arm64-apple-darwin*-ld and bin/x86_64-apple-darwin*-ld, says where that is. CLANG: see engine/c-on-linux.sh.
# The engine's Swift part comes from a build on a Mac, which .github/workflows/intel-second-try.yml keeps on the branch BUILT; a change in Swift needs a new one.
set -euo pipefail
BUILT=vmm-logs/52455965645-intel ENGINE_SUM=5af9daec4af8b5ae29121c6a51e7d582c908c1ac196d8b25f1b07b0a2b6547f0
top=$(cd "$(dirname "$0")/.." && pwd) here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1/guest" && out=$(cd "$1" && pwd)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
tools=${TOOLS:-$work/tools}; mkdir -p "$tools"
command -v llvm-objdump > /dev/null || PATH=$PATH:$(ls -d /usr/lib/llvm-*/bin | sort -V | tail -1)
[ "$(python3 -m ziglang version 2> /dev/null)" = 0.17.1 ] || { python3 -m pip install -q --target "$tools/zig" ziglang==0.17.1; export PYTHONPATH=$tools/zig; }
ZIG=$(python3 -c 'import os, ziglang; print(os.path.join(os.path.dirname(ziglang.__file__), "zig"))')
if [ -z "${CCTOOLS:-}" ]; then
  CCTOOLS=$tools/cctools
  [ -d "$CCTOOLS" ] || {
    curl -fsSL --retry 5 -o "$tools/mamba.tar.bz2" https://conda.anaconda.org/conda-forge/linux-64/micromamba-2.10.0-1.tar.bz2
    echo "ac4e93e4e20c41525042e7c789efc6a3a615a954dfed52afebe83ddafe4199ad  $tools/mamba.tar.bz2" | sha256sum -c --quiet
    tar -xjf "$tools/mamba.tar.bz2" -C "$tools" bin/micromamba
    "$tools/bin/micromamba" create -y -q -r "$tools/mamba" -p "$CCTOOLS" --override-channels -c conda-forge ld64_osx-arm64=956.6 cctools_osx-arm64=1030.6.3 ld64_osx-64=956.6 cctools_osx-64=1030.6.3 > /dev/null
  }
fi
if [ ! -f /usr/include/bzlib.h ] || [ ! -f /usr/include/zlib.h ]; then
  mkdir -p "$tools/headers" && (cd "$tools/headers" && apt-get download -qq libbz2-dev zlib1g-dev && for f in ./*.deb; do dpkg -x "$f" .; done)
  export HEADERS=$tools/headers/usr/include
fi
export TREE=$top ZIG
arm=$(ls "$CCTOOLS"/bin/arm64-apple-darwin*-ld) intel=$(ls "$CCTOOLS"/bin/x86_64-apple-darwin*-ld)

cd "$top"
git fetch -q --depth 1 https://github.com/0rg4n1z4t10n/macos-uvm "$BUILT"
for f in engine.a uvm-vmm-core LICENSE.engine; do git show "FETCH_HEAD:$f" > "$work/$f"; done
echo "$ENGINE_SUM  $work/engine.a" | sha256sum -c --quiet
EXTRA=$(printf 'libSystem %s\n' __dyld_get_image_vmaddr_slide _mach_thread_self _task_threads _thread_get_state _vm_deallocate _vm_read_overwrite) \
	"$here/engine/on-linux.sh" "$work/engine.a" "$work/uvm-vmm-core" "$work/engine"
LD64=$arm "$here/engine/c-on-linux.sh" "$work/engine"
rm -rf vmm/hv/build
LD64=$arm PATH=$top/packaging/linux/bin:$PATH make -s -C vmm/hv -j"$(nproc)" ENGINE="$work/engine" ARCH=arm64 GUEST_CC=/usr/bin/clang build/uvm-vmm-core
cp vmm/hv/build/uvm-vmm-core "$out/"

LD64=$intel ZIG="$ZIG cc" "$here/second-try/programs.sh" "$work/programs"
cp "$work/programs"/{agent,payload,recovery} "$out/"
cp "$here"/second-try/{functions.sh,ts,newdisk.pl} "$here"/recovery/{fetch.sh,xarsig.sh} "$here"/tests/{tests.sh,watch,collect,orders.sh,update.sh,install.sh,system-out.sh,jobs.txt} "$here/releases-intel.json" "$out/"
cp "$work/programs/guest"/{uvm-init,uvm-hand,uvm-show,uvm-no-sound,uvm-apps,uvm-apps-old,install-window.sh,changes-small,var-in-memory,old-terminal.sh,install-full.sh,full-first,install-old.sh,desktop.sh} "$out/guest/"
{ echo "The programs in this folder are part of uvm, under the Apache License 2.0, but for these."; echo; echo "uvm-vmm-core holds the engine of Hybrid Hypervisor:"; echo; cat "$work/LICENSE.engine"
  echo; echo "uvm-vmm-core holds parts of HyperKit and bhyve:"; echo; cat "$top/vmm/hv/LICENSE.hyperkit"; echo; cat "$top/LICENSE"; } > "$out/LICENSES.txt"
chmod 755 "$out"/{uvm-vmm-core,agent,payload,recovery,ts,watch,collect,fetch.sh,tests.sh} "$out"/guest/uvm-*
du -sk "$out" | awk '{ print $1 " KB" }'
