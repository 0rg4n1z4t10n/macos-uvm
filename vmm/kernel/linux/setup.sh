#!/bin/bash
# Lay out a directory with stand-ins for Apple's tools, so that ../build-xnu.sh runs on Linux (Ubuntu, clang 18).
# Usage: CCTOOLS=PREFIX setup.sh DIR PUREDARWIN    (PUREDARWIN: a checkout of github.com/PureDarwin/PureDarwin, for its iig output)
# Then:  env.sh DIR ../build-xnu.sh fetch deps headers kernel
set -euo pipefail
LX=$(mkdir -p "$1" && cd "$1" && pwd -P) PD=$2 here=$(cd "$(dirname "$0")" && pwd -P) LLVM=${LLVM:-/usr/lib/llvm-18/bin}
: "${CCTOOLS:?prefix with the ld64_osx-64 and cctools_osx-64 packages of conda-forge}"; LD64=$(echo "$CCTOOLS"/bin/x86_64-apple-darwin*-ld)
cp -R "$here/files/." "$LX/"
grep -rl '@LX@' "$LX"/{tools,shim,shim2,usrbin,hostinc,hostinc2,pytools} | xargs sed -i "s#@LX@#$LX#g"
sed -i "s#@LD64@#$LD64#" "$LX/tools/ld"; ln -sf "${LD64%ld}nmedit" "$LX/tools/nmedit"
ln -sf "${LD64%ld}strip" "$LX/tools/strip"
for t in nm objdump lipo otool; do ln -sf "$LLVM/llvm-$t" "$LX/tools/$t"; done
ln -sf "$LLVM/llvm-libtool-darwin" "$LX/tools/libtool"; ln -sf "$LLVM/llvm-dwarfdump" "$LX/tools/dwarfdump"
ln -sf "$LLVM/dsymutil" "$LX/tools/dsymutil"
for t in bison flex unifdef python3 git; do ln -sf "$(type -P $t)" "$LX/tools/$t"; done
ln -sf "$(command -v m4)" "$LX/tools/gm4"; ln -sf "$(command -v original-awk)" "$LX/shim/awk"
mkdir -p "$LX/iig"; cp "$PD"/src/Kernel/xnu/iokit/DriverKit/*.iig.cpp "$LX/iig/"
for f in "$LX"/iig/*.iig.cpp; do cp "$PD/src/Kernel/xnu/iokit/DriverKit/$(basename "$f" .iig.cpp).h" "$LX/iig/"; done
s=$LX/sdk/Platforms/MacOSX.platform/Developer/SDKs/MacOSX15.5.sdk/usr/include; mkdir -p "$s"; cp "$LX/hostinc/TargetConditionals.h" "$s/"
sed -i "s/IORPCMessageFromMach(rpc.message, false)/rpc.kernelContent/" "$LX"/iig/*.iig.cpp
xnu=$LX/work/src/xnu
ln -sfn "$xnu/osfmk/mach" "$LX/hostinc/mach"
mkdir -p "$LX/hostinc"/{i386,libkern,os,sys/_types} "$LX/kdk/System/Library/Extensions"
touch "$LX/hostinc"/{i386/types.h,i386/_types.h,i386/_param.h,libkern/OSByteOrder.h,sys/appleapiopts.h,sys/_types.h}
while read -r f; do : > "$LX/hostinc/sys/_types/$f"; done < "$here/files/sys-types.txt"
cat > "$LX/env.sh" <<EOF
#!/bin/bash
exec env PATH="$LX/shim2:$LX/usrbin:$LX/shim:\$PATH" KDKROOT="$LX/kdk" WORK="$LX/work" HOST_PATH="$LX/shim2:$LX/usrbin:$LX/shim" XNU_MAKE_ARGS="SYSCTL_HW_PHYSICALCPU=$(nproc) SYSCTL_HW_LOGICALCPU=$(nproc) MEMORY_SIZE=15000000000 HOST_CC=$LX/tools/hostcc HOST_CODESIGN=/bin/true PAX=/bin/true XCRUN=$LX/usrbin/xcrun PLUTIL=$LX/usrbin/plutil" "\$@"
EOF
chmod +x "$LX/env.sh"; echo "$LX/env.sh"
