#!/bin/bash
set -euo pipefail

usage() {
	cat <<'USAGE'
Usage: KDKROOT=/path/to/KDK.kdk WORK=/path/to/workdir build-xnu.sh [stage...]

Builds Apple's public xnu-11417.140.69 (macOS 15.6) for x86_64.

Stages, in order (default: all). A stage that is already done is skipped:
  fetch     clone the pinned sources
  deps      build mig, install availability.pl
  headers   install xnu's kernel headers, build libfirehose_kernel
  kernel    build the kernel and its dSYM
  check     check the kernel against what kmutil and the KDK's kernel need

Environment:
  HOST_PATH, XNU_MAKE_ARGS  set by linux/setup.sh
  KDKROOT        an installed Kernel Debug Kit; read by check, never downloaded
  WORK           work directory; must not contain spaces
  KERNEL_CONFIG  RELEASE (default) or DEVELOPMENT
  PATCHES        extra patches to apply on top, separated by spaces
  APPLE_CORECRYPTO  1 keeps Apple's corecrypto headers instead of linux/open/corecrypto
  VARIANT        name of the source and object tree (default: stock, or
                 patched when PATCHES is set); keep the name between runs
                 for an incremental build
  BUILD_LTO      0 (default) or 1
  JOBS           parallel jobs (default 4)
  FORCE          1 reruns the named stages even when they are done
  DEVELOPER_DIR  the Xcode to use (default: xcode-select -p)

The last line of output is KERNEL=<path> DSYM=<path>.
USAGE
}

say() { printf '==> %s\n' "$*" >&2; }
die() { printf 'build-xnu: error: %s\n' "$*" >&2; exit 1; }

DARWIN_VERSION=24.6.0
OSS=https://github.com/apple-oss-distributions

XNU_TAG=xnu-11417.140.69
XNU_COMMIT=43a90889846e00bfb5cf1d255cdc0a701a1e05a4
XNU_DATE='Wed Aug 20 17:53:03 UTC 2025'
MIG_TAG=bootstrap_cmds-138
MIG_COMMIT=c71d2d72f48995baaea76148f61002e5299841de
AVAILABILITY_TAG=AvailabilityVersions-151
AVAILABILITY_COMMIT=80d3cf03b6e9a9eebe90be15bea964dfa10c476e
DISPATCH_TAG=libdispatch-1521.140.2
DISPATCH_COMMIT=934ff27e48ab7a6ee799442c5f19ebbb990567e8

TRUSTCACHE_COMMIT=1b191cb58250d0705d8a51287127505aa4bc0789
TRUSTCACHE_SHA256='a8e2994a5b6ec61e3aaab6516d82041f629322a76bb4ee1339a172aaea14417a  API.h
03e945ba48a3b3400012d42fc1b97fb70bc59835985c2921e8173369e40301bf  RawTypes.h
d15cae97bb0c7cfa690b6ffa71805c7aa0c774e7c0bd23095d6684f564674b44  Return.h
8a00ff78528dcb7b512b8143d49ac097b2d671746dceeb33985804d7fef43275  Types.h
b46f595b3744cf0de5d25ec6f32bdf559f23d3bc25bd4aaf4696cd6e9d1f2e62  TypesConfig.h'

case "${1:-}" in
-h | --help) usage; exit 0 ;;
esac

HERE=$(cd "$(dirname "$0")" && pwd -P)
KERNEL_CONFIG=${KERNEL_CONFIG:-RELEASE}
BUILD_LTO=${BUILD_LTO:-0}
JOBS=${JOBS:-4}
FORCE=${FORCE:-0}
PATCHES=${PATCHES:-}
if [ -n "$PATCHES" ]; then
	VARIANT=${VARIANT:-patched}
else
	VARIANT=${VARIANT:-stock}
fi

[ "$(uname -s)" = Darwin ] || die "needs macOS"
[ -n "${KDKROOT:-}" ] || die "KDKROOT is not set"
[ -d "$KDKROOT/System/Library/Extensions" ] || die "KDKROOT has no Kernel Debug Kit: $KDKROOT"
[ -n "${WORK:-}" ] || die "WORK is not set"
case "$KERNEL_CONFIG" in RELEASE | DEVELOPMENT) ;; *) die "KERNEL_CONFIG must be RELEASE or DEVELOPMENT: $KERNEL_CONFIG" ;; esac
case "$BUILD_LTO" in 0 | 1) ;; *) die "BUILD_LTO must be 0 or 1: $BUILD_LTO" ;; esac
case "$VARIANT" in *[!A-Za-z0-9._-]*) die "VARIANT may hold only letters, digits, '.', '_' and '-': $VARIANT" ;; esac
for p in $PATCHES; do
	[ -f "$p" ] || die "no such patch: $p"
done

mkdir -p "$WORK"
WORK=$(cd "$WORK" && pwd -P)
KDKROOT=$(cd "$KDKROOT" && pwd -P)
case "$WORK" in *[[:space:]]*) die "WORK must not contain spaces: $WORK" ;; esac

DEVELOPER_DIR=${DEVELOPER_DIR:-$(xcode-select -p)}
[ -d "$DEVELOPER_DIR/Platforms/MacOSX.platform" ] || die "needs a full Xcode, not the command line tools: $DEVELOPER_DIR"
export DEVELOPER_DIR

OPEN=$HERE/linux/open
SRC=$WORK/src
ROOT=$WORK/root
TOOLS=$WORK/tools
STAMPS=$WORK/stamps
LOGS=$WORK/logs
KINC=$ROOT/usr/local/include/kernel
KLIB=$ROOT/usr/local/lib/kernel
KFW=$ROOT/System/Library/Frameworks/Kernel.framework/Versions/A

TREE=$WORK/variants/$VARIANT/xnu
OBJ=$WORK/variants/$VARIANT/obj-lto$BUILD_LTO
OUT=$OBJ/${KERNEL_CONFIG}_X86_64
if [ "$KERNEL_CONFIG" = RELEASE ]; then
	KERNEL=$OUT/kernel
else
	KERNEL=$OUT/kernel.development
fi

mkdir -p "$SRC" "$ROOT" "$TOOLS" "$STAMPS" "$LOGS"

clean_env() {
	env -i PATH="${HOST_PATH:+$HOST_PATH:}/usr/bin:/bin:/usr/sbin:/sbin" HOME="$HOME" USER="$(id -un)" \
		LOGNAME="$(id -un)" TMPDIR="${TMPDIR:-/tmp}" LANG=C \
		DEVELOPER_DIR="$DEVELOPER_DIR" "$@"
}

logged() {
	local log=$1 status
	shift
	set +e
	(set -e; "$@") >"$log" 2>&1
	status=$?
	set -e
	if [ "$status" -ne 0 ]; then
		grep -nE '(error|fatal):|\*\*\*|ld: |Undefined symbols|exported name not in' "$log" | head -60 >&2 || true
		tail -40 "$log" >&2
		die "failed with status $status, full log: $log"
	fi
}

toolchain_id() {
	xcodebuild -version | tr '\n' ' '
	xcrun --sdk macosx --show-sdk-version
}

fetch_repo() {
	local dir=$SRC/$1 tag=$2 commit=$3
	if [ "$(git -C "$dir" rev-parse HEAD 2>/dev/null)" = "$commit" ]; then
		return
	fi
	rm -rf "$dir"
	git init -q "$dir"
	git -C "$dir" remote add origin "$OSS/$1.git"
	git -C "$dir" fetch -q --depth 1 origin "refs/tags/$tag:refs/tags/$tag"
	[ "$(git -C "$dir" rev-parse "$tag^{commit}")" = "$commit" ] || die "$tag is not commit $commit"
	git -C "$dir" -c advice.detachedHead=false checkout -q "$commit"
}

stage_fetch() {
	local dir=$SRC/TrustCache f
	fetch_repo xnu "$XNU_TAG" "$XNU_COMMIT"
	fetch_repo bootstrap_cmds "$MIG_TAG" "$MIG_COMMIT"
	fetch_repo AvailabilityVersions "$AVAILABILITY_TAG" "$AVAILABILITY_COMMIT"
	fetch_repo libdispatch "$DISPATCH_TAG" "$DISPATCH_COMMIT"
	mkdir -p "$dir"
	for f in API RawTypes Return Types TypesConfig; do
		curl -fsSL --retry 3 -o "$dir/$f.h" \
			"https://raw.githubusercontent.com/apple-oss-distributions/xnu/$TRUSTCACHE_COMMIT/EXTERNAL_HEADERS/TrustCache/$f.h"
	done
	(cd "$dir" && printf '%s\n' "$TRUSTCACHE_SHA256" | shasum -a 256 -c - >&2) || die "TrustCache headers do not match their checksums"
}

build_mig() {
	local obj=$TOOLS/obj/migcom src=$SRC/bootstrap_cmds/migcom.tproj f files=
	rm -rf "$obj"
	mkdir -p "$obj" "$TOOLS/bin" "$TOOLS/libexec"
	(cd "$obj" &&
		M4=$(xcrun -find gm4) &&
		export M4 &&
		xcrun bison -y -d "$src/parser.y" &&
		xcrun flex "$src/lexxer.l")
	for f in error global header mig routine server statement string type user utils; do
		files="$files $src/$f.c"
	done
	# shellcheck disable=SC2086
	xcrun --sdk macosx clang -std=gnu11 -O2 -w -DMIG_VERSION="\"$MIG_TAG\"" -I"$src" -I"$obj" \
		"$obj/y.tab.c" "$obj/lex.yy.c" $files -o "$TOOLS/libexec/migcom"
	install -m 0755 "$src/mig.sh" "$TOOLS/bin/mig"
	"$TOOLS/bin/mig" -version
}

install_availability() {
	local cmake ninja
	cmake=$(command -v cmake) || die "cmake not found"
	ninja=$(command -v ninja) || die "ninja not found"
	rm -rf "$TOOLS/obj/availability"
	clean_env make -C "$SRC/AvailabilityVersions" install CMAKE="$cmake" NINJA="$ninja" \
		OBJROOT="$TOOLS/obj/availability" SYMROOT="$TOOLS/obj/availability.sym" DSTROOT="$ROOT" \
		RC_ProjectNameAndBuildVersion="$AVAILABILITY_TAG"
	[ -x "$ROOT/usr/local/libexec/availability.pl" ]
}

write_alias_wrapper() {
	cat >"$TOOLS/bin/make_symbol_aliasing" <<WRAPPER
#!/bin/bash
exec "$SRC/xnu/bsd/sys/make_symbol_aliasing.sh" "$ROOT" "\$2"
WRAPPER
	chmod 0755 "$TOOLS/bin/make_symbol_aliasing"
}

stage_deps() {
	logged "$LOGS/mig.log" build_mig
	logged "$LOGS/availability.log" install_availability
	write_alias_wrapper
}

xnu_make() {
	local target=$1 tree=$2 obj=$3 config=$4 lto=$5 dst=$6
	mkdir -p "$obj"
	(cd "$tree" && clean_env \
		KERNEL_BUILD_DATE="$XNU_DATE" \
		KERNEL_BUILD_OBJROOT="$XNU_TAG-$VARIANT/${config}_X86_64" \
		make -j"$JOBS" "$target" \
		SRCROOT="$tree" OBJROOT="$obj" SYMROOT="$obj.sym" DSTROOT="$dst" \
		SDKROOT=macosx KDKROOT= \
		TARGET_CONFIGS="$config X86_64 NONE" \
		RC_DARWIN_KERNEL_VERSION="$DARWIN_VERSION" \
		MIG="$TOOLS/bin/mig" MIGCOM="$TOOLS/libexec/migcom" \
		MAKE_SYMBOL_ALIASING="$TOOLS/bin/make_symbol_aliasing" \
		INCFLAGS_SDK="-I$KINC" LDFLAGS_KERNEL_SDK="-L$KLIB" \
		TIGHTBEAM_EXPORTS= DO_CTFMERGE=0 \
		BUILD_LTO="$lto" BUILD_WERROR=0 LOGCOLORS=n VERBOSE=YES ${XNU_MAKE_ARGS:-})
}

build_libfirehose() {
	local src=$SRC/libdispatch obj=$TOOLS/obj/libfirehose_kernel sdk status=0
	sdk=$(xcrun --sdk macosx --show-sdk-path)
	rm -rf "$obj"
	mkdir -p "$obj/include" "$KINC/os" "$KLIB"
	cp "$sdk/usr/include/TargetConditionals.h" "$obj/include/"

	xcrun unifdef -DKERNEL=1 -DOS_FIREHOSE_SPI=1 -DOS_VOUCHER_ACTIVITY_SPI_TYPES=1 \
		-UOS_VOUCHER_ACTIVITY_SPI "$src/os/firehose_buffer_private.h" \
		>"$obj/firehose_buffer_private.h" || status=$?
	[ "$status" -le 1 ]
	grep -q '__firehose_buffer_kernel_chunk_count' "$obj/firehose_buffer_private.h"
	install -m 0644 "$obj/firehose_buffer_private.h" "$KINC/os/firehose_buffer_private.h"

	xcrun --sdk macosx clang -arch x86_64 -mmacosx-version-min=15.0 -c -Os -g \
		-std=gnu11 -mkernel -nostdinc \
		-DKERNEL=1 -DDISPATCH_USE_DTRACE=0 \
		-DOS_ATOMIC_CONFIG_MEMORY_ORDER_DEPENDENCY=1 -DOS_ATOMIC_CONFIG_STARVATION_FREE_ONLY=0 \
		-I"$src" -I"$KFW/PrivateHeaders" -I"$KFW/Headers" \
		-I"$ROOT/usr/local/include/os" -I"$ROOT/usr/local/include/firehose" \
		-I"$obj/include" \
		"$src/src/firehose/firehose_buffer.c" -o "$obj/firehose_buffer.o"
	rm -f "$KLIB/libfirehose_kernel.a"
	xcrun libtool -static -o "$KLIB/libfirehose_kernel.a" "$obj/firehose_buffer.o"
}

stage_headers() {
	mkdir -p "$KINC/TrustCache" "$KINC/CodeSignature"
	install -m 0644 "$SRC"/TrustCache/*.h "$KINC/TrustCache/"
	sed -e '/^typedef struct _TrustCache {/,/^}/{/\*prev;/d;s/^\( *\)TCType_t type;/&\
\1bool tombstoned;/;}' "$SRC/TrustCache/Types.h" >"$KINC/TrustCache/Types.h"
	install -m 0644 "$HERE/include/CodeSignature/Entitlements.h" "$KINC/CodeSignature/"
	logged "$LOGS/installhdrs.log" xnu_make installhdrs "$SRC/xnu" "$TOOLS/obj/xnu-headers" RELEASE 0 "$ROOT"
	logged "$LOGS/libfirehose_kernel.log" build_libfirehose
}

crypto_key() {
	[ -n "${APPLE_CORECRYPTO:-}" ] || cat "$OPEN"/corecrypto/*.h "$OPEN"/corecrypto-internal/*.h | shasum -a 256
}

prepare_tree() {
	local want stamp=$STAMPS/tree.$VARIANT p
	# shellcheck disable=SC2086
	want=$XNU_COMMIT$(crypto_key)$(for p in $PATCHES; do shasum -a 256 <"$p"; done)
	if [ -d "$TREE" ] && [ "$(cat "$stamp" 2>/dev/null)" = "$want" ]; then
		return
	fi
	rm -f "$stamp"
	if [ ! -d "$TREE" ]; then
		mkdir -p "$(dirname "$TREE")"
		git -C "$SRC/xnu" worktree prune
		git -C "$SRC/xnu" worktree add -q --detach "$TREE" "$XNU_COMMIT"
	fi
	git -C "$TREE" reset -q --hard "$XNU_COMMIT"
	git -C "$TREE" clean -q -fdx
	for p in $PATCHES; do
		p=$(cd "$(dirname "$p")" && pwd -P)/$(basename "$p")
		say "applying $p"
		git -C "$TREE" apply --check "$p" || die "does not apply to $XNU_TAG with the patches before it: $p"
		git -C "$TREE" apply "$p"
	done
	if [ -z "${APPLE_CORECRYPTO:-}" ]; then
		rm -f "$TREE"/EXTERNAL_HEADERS/corecrypto/*
		cp "$OPEN"/corecrypto/*.h "$TREE/EXTERNAL_HEADERS/corecrypto/"
		cp "$OPEN"/corecrypto-internal/*.h "$TREE/osfmk/corecrypto/"
	fi
	printf '%s\n' "$want" >"$stamp"
}

stage_kernel() {
	prepare_tree
	logged "$LOGS/kernel.$VARIANT.$KERNEL_CONFIG.lto$BUILD_LTO.log" \
		xnu_make all "$TREE" "$OBJ" "$KERNEL_CONFIG" "$BUILD_LTO" "$OBJ.dst"
	[ -f "$KERNEL" ] || die "make succeeded without $KERNEL"
	[ -d "$KERNEL.dSYM" ] || die "make succeeded without $KERNEL.dSYM"
}

stage_check() {
	local apple
	apple=$KDKROOT/System/Library/Kernels/$(basename "$KERNEL")
	[ -f "$KERNEL" ] || die "no kernel to check, run the kernel stage first: $KERNEL"
	xcrun python3 -I "$HERE/check-kernel.py" --version "$DARWIN_VERSION" \
		--dwarfdump "$(xcrun -find dwarfdump)" "$KERNEL" "$apple" >&2
}

stage_key() {
	case "$1" in
	fetch) printf '%s\n' "$XNU_COMMIT $MIG_COMMIT $AVAILABILITY_COMMIT $DISPATCH_COMMIT $TRUSTCACHE_COMMIT" ;;
	deps) stage_key fetch; toolchain_id ;;
	headers) stage_key deps; shasum -a 256 <"$HERE/include/CodeSignature/Entitlements.h"; echo tombstoned ;;
	kernel)
		stage_key headers
		crypto_key
		# shellcheck disable=SC2086
		for p in $PATCHES; do shasum -a 256 <"$p"; done
		;;
	esac
}

run_stage() {
	local stage=$1 stamp key start
	case "$stage" in
	kernel) stamp=$STAMPS/kernel.$VARIANT.$KERNEL_CONFIG.lto$BUILD_LTO ;;
	*) stamp=$STAMPS/$stage ;;
	esac
	if [ "$stage" = check ]; then
		say "check"
		stage_check
		return
	fi
	key=$(stage_key "$stage")
	if [ "$FORCE" != 1 ] && [ "$(cat "$stamp" 2>/dev/null)" = "$key" ]; then
		if [ "$stage" != kernel ] || { [ -f "$KERNEL" ] && [ -d "$KERNEL.dSYM" ]; }; then
			say "$stage: already done"
			return
		fi
	fi
	case "$stage" in
	deps) require_stage fetch ;;
	headers) require_stage deps ;;
	kernel) require_stage headers ;;
	esac
	rm -f "$stamp"
	say "$stage"
	start=$(date +%s)
	"stage_$stage"
	printf '%s\n' "$key" >"$stamp"
	printf '%s %s %ss\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(basename "$stamp")" "$(($(date +%s) - start))" |
		tee -a "$LOGS/times.log" >&2
}

require_stage() {
	[ "$(cat "$STAMPS/$1" 2>/dev/null)" = "$(stage_key "$1")" ] || die "run the $1 stage first"
}

if [ $# -eq 0 ]; then
	set -- fetch deps headers kernel check
fi
for stage in "$@"; do
	case "$stage" in
	fetch | deps | headers | kernel | check) ;;
	*) usage >&2; die "unknown stage: $stage" ;;
	esac
done
for stage in "$@"; do
	run_stage "$stage"
done

if [ -f "$KERNEL" ]; then
	printf 'KERNEL=%s DSYM=%s\n' "$KERNEL" "$KERNEL.dSYM"
fi
