#!/bin/bash
# build.sh OUT: on Linux, compile for both kinds of Mac the small programs that workflows expect and Apple's recovery lacks:
# gzip bzip2 xz zstd zip make rsync diff cmp patch, and of the coreutils du base64 readlink realpath install timeout tac and the sha*sum family, and the library libffi. Needs zig on PATH or in ZIG. With SRC=DIR takes the archives from there.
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

libffi() { # DIR ARCH CPU: without its configure, which needs a Mac's tools
  local s=$1 target=X86_64 table=0 long=1 dir=x86 files="x86/ffi64.c x86/ffiw64.c x86/unix64.S x86/win64.S" list=() f
  [ "$2" = arm64 ] && target=AARCH64 table=1 long=0 dir=aarch64 files="aarch64/ffi.c aarch64/sysv.S"
  mkdir -p "$s/uvm" "$out/$2/lib"
  sed "s/@VERSION@/3.5.2/g; s/@FFI_VERSION_STRING@/3.5.2/; s/@FFI_VERSION_NUMBER@/30502/; s/@TARGET@/$target/; s/@HAVE_LONG_DOUBLE@/$long/; s/@FFI_EXEC_TRAMPOLINE_TABLE@/$table/" "$s/include/ffi.h.in" > "$s/uvm/ffi.h"
  { printf '#define %s 1\n' HAVE_ALLOCA_H HAVE_AS_CFI_PSEUDO_OP HAVE_AS_X86_PCREL HAVE_HIDDEN_VISIBILITY_ATTRIBUTE HAVE_MEMCPY HAVE_MKOSTEMP HAVE_MMAP HAVE_MMAP_ANON HAVE_SYS_STAT_H HAVE_SYS_MMAN_H STDC_HEADERS
    printf '#define EH_FRAME_FLAGS "a"\n#define SIZEOF_DOUBLE 8\n#define SIZEOF_SIZE_T 8\n'
    if [ $table = 1 ]; then printf '#define FFI_EXEC_TRAMPOLINE_TABLE 1\n#define SIZEOF_LONG_DOUBLE 8\n'; else printf '#define FFI_MMAP_EXEC_WRIT 1\n#define HAVE_LONG_DOUBLE 1\n#define SIZEOF_LONG_DOUBLE 16\n'; fi
    printf '#ifdef LIBFFI_ASM\n#define FFI_HIDDEN(name) .private_extern name\n#else\n#define FFI_HIDDEN __attribute__ ((visibility ("hidden")))\n#endif\n'; } > "$s/uvm/fficonfig.h"
  for f in prep_cif.c types.c raw_api.c java_raw_api.c closures.c tramp.c $files; do list+=("$s/src/$f"); done
  "$zig" cc -target "$3-macos.13.0" -shared -Os -w -DHAVE_CONFIG_H -I"$s/uvm" -I"$s/include" -I"$s/src/$dir" -I"$s" -Wl,-install_name,/Volumes/basics/lib/libffi.dylib \
    -Wl,-compatibility_version,1.0.0 -Wl,-current_version,40.0.0 -o "$out/$2/lib/libffi.dylib" "${list[@]}"
}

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
    libffi) libffi "$PWD" "$arch" "$cpu" ;;
    patch) conf --disable-xattr; make -j"$jobs"; cp src/patch "$dest/bin/" ;;
  esac
  for l in COPYING LICENSE COPYING.GPLv2; do if [ -f "$l" ]; then cp "$l" "$dest/licences/$name-$l"; fi; done
}

if [ -n "$one" ]; then build $one; exit; fi

failed=0
for name in ${ONLY:-gzip bzip2 xz zstd zip make rsync coreutils diffutils patch libffi}; do
  for arch in ${ARCHES:-x86_64 arm64}; do
    if WORK=$work SRC=$src "$0" --one "$arch" "$name" "$out" > "$out/$name-$arch.log" 2>&1; then echo "$name $arch: built"; else echo "$name $arch: FAILED"; tail -5 "$out/$name-$arch.log"; failed=1; fi
  done &
done
wait
for arch in ${ARCHES:-x86_64 arm64}; do cp "$here"/bin/* "$out/$arch/bin/"; chmod 755 "$out/$arch/bin"/*; done
rm -rf "$work"
