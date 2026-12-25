#!/bin/bash
# build.sh OUT: on Linux, compile for both kinds of Mac the small programs that workflows expect and Apple's recovery lacks:
# gzip bzip2 xz zstd zip make rsync diff cmp patch, and of the coreutils du base64 readlink realpath install timeout tac and the sha*sum family. Needs zig on PATH or in ZIG. With SRC=DIR takes the archives from there.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
one=''; [ "$1" = --one ] && { one="$2 $3"; shift 3; }
mkdir -p "$1"; out=$(cd "$1" && pwd)
zig=${ZIG:-zig} work=${WORK:-$(mktemp -d)} jobs=$(nproc)
src=${SRC:-$work/src}; mkdir -p "$src"
if [ -z "${SRC:-}$one" ]; then
  while read -r name _ url sum; do
    case $name in ''|\#*) continue ;; esac
    f=$src/${name}_${url##*/}
    curl -fsSL --connect-timeout 20 --retry 2 -o "$f" "$url" || curl -fsSL --retry 2 -o "$f" "${url/ftp.gnu.org/mirrors.kernel.org}"
    echo "$sum  $f" | sha256sum -c --quiet
  done < "$here/sources.lock"
fi
unpack() { mkdir -p "$2"; tar -xf "$(ls "$src/$1"_* | head -1)" -C "$2" --strip-components 1; }

build() { # ARCH NAME
  local arch=$1 name=$2 dir=$work/$1/$2 dest=$out/$1 cpu=$1 opts=()
  [ "$arch" = arm64 ] && cpu=aarch64
  mkdir -p "$dest/bin" "$dest/licences"
  unpack "$name" "$dir"; cd "$dir"
  mkdir -p "$work/$arch/$name-tools"
  printf '#!/bin/sh\nexec "%s" cc -target %s-macos.13.0 "$@"\n' "$zig" "$cpu" > "$work/$arch/$name-tools/cc"
  for t in ar ranlib; do printf '#!/bin/sh\nexec "%s" %s "$@"\n' "$zig" "$t" > "$work/$arch/$name-tools/$t"; done
  chmod +x "$work/$arch/$name-tools"/*
  export CC=$work/$arch/$name-tools/cc AR=$work/$arch/$name-tools/ar RANLIB=$work/$arch/$name-tools/ranlib CFLAGS="-Os -std=gnu11 -Wno-error"
  conf() { ./configure --host="$cpu-apple-darwin22" --build=x86_64-linux-gnu --prefix=/usr/local --disable-nls "$@"; }
  case $name in
    gzip) conf; make -j"$jobs"; cp gzip "$dest/bin/"; printf '#!/bin/sh\nexec gzip -d "$@"\n' > "$dest/bin/gunzip"; printf '#!/bin/sh\nexec gzip -cd "$@"\n' > "$dest/bin/zcat" ;;
    make) conf --without-guile; make -j"$jobs"; cp make "$dest/bin/"; ln -sf make "$dest/bin/gmake" ;;
    xz) conf --disable-shared --disable-doc --disable-scripts; make -j"$jobs"; cp src/xz/xz "$dest/bin/"; for l in unxz xzcat lzma unlzma; do ln -sf xz "$dest/bin/$l"; done ;;
    zstd) make -C programs zstd-release UNAME=Darwin TARGET_SYSTEM=Darwin CC="$CC" AR="$AR" HAVE_ZLIB=0 HAVE_LZMA=0 HAVE_LZ4=0 -j"$jobs"; cp programs/zstd "$dest/bin/"; for l in unzstd zstdcat zstdmt; do ln -sf zstd "$dest/bin/$l"; done ;;
    bzip2) make -j"$jobs" bzip2 CC="$CC" AR="$AR" RANLIB="$RANLIB" CFLAGS="-Os -D_FILE_OFFSET_BITS=64"; cp bzip2 "$dest/bin/"; ln -sf bzip2 "$dest/bin/bunzip2"; ln -sf bzip2 "$dest/bin/bzcat" ;;
    zip) make -f unix/Makefile zip CC="$CC" CPP="$CC -E" CFLAGS="-Os -I. -DUNIX -DUIDGID_NOT_16BIT -DLARGE_FILE_SUPPORT -DZIP64_SUPPORT -DUNICODE_SUPPORT -DSTORE_UNIX_UIDs_GIDs -DHAVE_DIRENT_H -DHAVE_TERMIOS_H -DNO_BZIP2_SUPPORT -Wno-implicit-function-declaration -Wno-implicit-int -Wno-deprecated-non-prototype -Wno-date-time -Wno-int-conversion" LFLAGS1= OBJA= OCRCU8= OCRCTB=; cp zip "$dest/bin/" ;;
    rsync) conf --disable-idn --disable-acl-support --disable-xattr-support --disable-openssl --disable-xxhash --disable-zstd --disable-lz4 --disable-md2man --with-included-popt --with-included-zlib --disable-iconv --disable-roll-simd --disable-md5-asm; make -j"$jobs" rsync; cp rsync "$dest/bin/" ;;
    coreutils) sed -i "s/t, leapsec)/t, (int) leapsec)/" lib/posixtm.c; FORCE_UNSAFE_CONFIGURE=1 ac_cv_func_pipe2=no conf --without-gmp --without-openssl --disable-acl --disable-xattr
      local l tools=(du sha1sum sha224sum sha256sum sha384sum sha512sum md5sum base64 readlink realpath tac timeout ginstall)
      printf 'uvm: $(BUILT_SOURCES)\n\t$(MAKE) %s\n' "$(printf 'src/%s ' "${tools[@]}")" >> Makefile
      make -j"$jobs" uvm; for l in "${tools[@]}"; do cp "src/$l" "$dest/bin/${l/ginstall/install}"; done ;;
    diffutils) printf "#include <unistd.h>\n#include <mach/mach.h>\n" > lib/libc.h; : > lib/nlist.h; gl_cv_func_strcasecmp_works=yes conf; make -j"$jobs"; cp src/cmp src/diff src/diff3 "$dest/bin/" ;;
    patch) conf --disable-xattr; make -j"$jobs"; cp src/patch "$dest/bin/" ;;
  esac
  for l in COPYING LICENSE COPYING.GPLv2; do if [ -f "$l" ]; then cp "$l" "$dest/licences/$name-$l"; fi; done
}

if [ -n "$one" ]; then build $one; exit; fi

failed=0
for name in ${ONLY:-gzip bzip2 xz zstd zip make rsync coreutils diffutils patch}; do
  for arch in ${ARCHES:-x86_64 arm64}; do
    if WORK=$work SRC=$src "$0" --one "$arch" "$name" "$out" > "$out/$name-$arch.log" 2>&1; then echo "$name $arch: built"; else echo "$name $arch: FAILED"; tail -5 "$out/$name-$arch.log"; failed=1; fi
  done &
done
wait
for arch in ${ARCHES:-x86_64 arm64}; do cp "$here"/bin/* "$out/$arch/bin/"; chmod 755 "$out/$arch/bin"/*; done
rm -rf "$work"
