#!/bin/bash
# Find, on Linux, what would waste a Mac runner's time: check.sh [-C TREE] [--no-shellcheck]
# [--no-build] [--strict] [FILE]...   FILEs are paths from the repository's root (default: all
# tracked ones). Prints "path:line: problem" lines and exits 1 if there are any. -C checks
# another checkout with this one's rules; --strict fails when a part's tools can't be had.
# What it needs and doesn't find it takes from apt and PyPI, into ~/.cache/macos-uvm-check.
set -uo pipefail
ZIG_VERSION=0.15.2 ACTIONLINT_VERSION=1.7.12
ACTIONLINT_SHA256=8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8
here=$(cd "$(dirname "$0")" && pwd)
tree=$(git -C "$here" rev-parse --show-toplevel) build=1 lint=1 strict=0 files=()
while [ $# -gt 0 ]; do
  case $1 in
    -C) tree=$(cd "$2" && pwd) || exit 2; shift ;;
    --no-shellcheck) lint=0 ;;
    --no-build) build=0 ;;
    --strict) strict=1 ;;
    -h|--help) sed -n '2,/^set /s/^# //p' "$0"; exit ;;
    -*) echo "check.sh: unknown option $1" >&2; exit 2 ;;
    *) files+=("${1#"$tree"/}") ;;
  esac
  shift
done
cd "$tree" || exit 2
all=()
while IFS= read -r f; do [ -f "$f" ] && all+=("$f"); done < <(
  if [ "$(git rev-parse --show-toplevel 2>/dev/null)" = "$tree" ]; then git ls-files; else find . -type f -not -path '*/build/*' | sed 's|^\./||'; fi)
for f in ${files[@]+"${files[@]}"}; do [ -f "$f" ] || { echo "$f: no such file"; exit 1; }; done
whole=; [ ${#files[@]} -eq 0 ] && whole=1 && files=("${all[@]}")
cache=${XDG_CACHE_HOME:-$HOME/.cache}/macos-uvm-check
out=$(mktemp -d); trap 'rm -r "$out"' EXIT
mkdir -p "$cache"

skip() { if [ "$strict" = 1 ]; then echo "$1: could not be checked: $2"; else echo "note: $1 not checked: $2"; fi; }
pypi() { # FOLDER PACKAGE...
  [ -f "$cache/$1/done" ] && return
  local d; d=$(mktemp -d "$cache/new.XXXXXX")
  python3 -m pip install -q --disable-pip-version-check --root-user-action=ignore --no-deps --target "$d" "${@:2}" > "$out/pip-$1.log" 2>&1 &&
    touch "$d/done" && { [ -d "$cache/$1" ] || mv "$d" "$cache/$1"; }
}
picked() { printf '%s\n' "${files[@]}" | grep -E "$1"; }

scripts() {
  pypi "python-$(python3 -c 'import sys; print("%d.%d" % sys.version_info[:2])')" pyflakes==4.1.0 pyyaml==6.0.5 ||
    skip "undefined Python names and workflows" "no pyflakes and PyYAML from PyPI"
  PYTHONPATH=$(printf '%s:' "$cache"/python-*) python3 "$here/check/scripts.py" ${whole:+--all} "$tree" "${files[@]}"
}
shell() {
  local list; list=$(picked '\.sh$') || return
  command -v shellcheck > /dev/null || { [ "$(id -u)" = 0 ] || sudo=sudo; ${sudo:-} apt-get install -y -qq shellcheck > "$out/apt.log" 2>&1; }
  command -v shellcheck > /dev/null || { skip "shell scripts by shellcheck" "it could not be installed"; return; }
  xargs -P "$(nproc)" -n 12 shellcheck -s bash -f gcc -S warning <<< "$list" > "$out/shellcheck"
  grep ': error: ' "$out/shellcheck" | grep -v 'SC2148\|SC1091\|SC2068' | sort -t: -k1,1 -k2,2n
  grep 'SC2154' "$out/shellcheck" | sort -u -t: -k1,1 -k2,2n | sed 's/^/note: /'
}
workflows() {
  local list d; list=$(picked '^\.github/workflows/') || return
  d=$cache/actionlint-$ACTIONLINT_VERSION
  [ -x "$d/actionlint" ] || {
    mkdir -p "$d" && curl -fsSL -m 60 -o "$d/a.tgz" "https://github.com/rhysd/actionlint/releases/download/v$ACTIONLINT_VERSION/actionlint_${ACTIONLINT_VERSION}_linux_amd64.tar.gz" &&
      echo "$ACTIONLINT_SHA256  $d/a.tgz" | sha256sum -c --quiet && tar -C "$d" -xzf "$d/a.tgz" actionlint
  } > "$out/actionlint.log" 2>&1 || { skip "workflows by actionlint" "it could not be downloaded"; return; }
  xargs "$d/actionlint" -shellcheck= -pyflakes= -oneline -ignore 'label .* is unknown' <<< "$list"
}
c_code() {
  picked '^vmm/(hv|guest|tools)/.*(\.[chdS]|Makefile)$' > /dev/null || return
  pypi "zig-$ZIG_VERSION" "ziglang==$ZIG_VERSION" || { skip "C for macOS" "no ziglang $ZIG_VERSION from PyPI"; return; }
  ZIG_GLOBAL_CACHE_DIR=$cache/zig-objects "$here/check/build.sh" "$tree" "$cache/zig-$ZIG_VERSION/ziglang/zig" "${all[@]}"
}
licences() {
  python3 "$here/check/licences.py" "$tree" ${files[@]+"${files[@]}"}
  [ -z "$whole" ] || python3 "$here/check/test_licences.py" > "$out/licences.log" 2>&1 || { echo "vmm/ci/check/licences.py: its tests fail:"; tail -4 "$out/licences.log"; }
  [ -z "$whole" ] || python3 "$here/series/test_series.py" > "$out/series.log" 2>&1 || { echo "vmm/ci/series/series.py: its tests fail:"; tail -4 "$out/series.log"; }
}
swift_code() {
  local list f; list=$(picked '\.swift$') || return
  command -v swiftc > /dev/null || { echo "note: Swift not checked: no swiftc here"; return; }
  while read -r f; do swiftc -frontend -parse "$f" 2>&1 | grep -E '^[^ ]+:[0-9]+:[0-9]+: error:'; done <<< "$list"
}

parts=(scripts workflows licences)
[ "$lint" = 1 ] && parts+=(shell)
[ "$build" = 1 ] && parts+=(c_code)
parts+=(swift_code)
for p in "${parts[@]}"; do $p > "$out/$p.txt" 2> "$out/$p.err" & done
wait
for p in "${parts[@]}"; do
  cat "$out/$p.txt"
  [ -s "$out/$p.err" ] && { echo "$p: check.sh itself failed:"; tail -5 "$out/$p.err"; }
done > "$out/all"
grep '^note:' "$out/all"
n=$(grep -vc '^note:' "$out/all") || { echo "check.sh: ${#files[@]} files, no problems, $SECONDS s"; exit 0; }
grep -v '^note:' "$out/all"
echo "check.sh: $n problem lines, $SECONDS s"
exit 1
