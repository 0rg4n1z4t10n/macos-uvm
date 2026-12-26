#!/bin/bash
# tool.sh TOOL OUT: on Linux, download TOOL's macOS files for both kinds of Mac, check them, run the recipe's install
# script on them as the VM would, and compare the result with the recovery base. Then run the tool's test with the
# Linux build of the same tool, where this runner has one, to test the test.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
tool=$1; mkdir -p "$2"; out=$(cd "$2" && pwd)
export UVM_LAYERS_CACHE=${RUNNER_TEMP:-/tmp}/layers
if [ "$tool" = basics ]; then
  pip install -q --target "${RUNNER_TEMP:-/tmp}/zig" ziglang
  ZIG=${RUNNER_TEMP:-/tmp}/zig/ziglang/zig "$here/basics/build.sh" "$out/built"
  for arch in x86_64 arm64; do python3 -I "$here/tools/analyze.py" --json "$out/$tool-$arch.json" "$here/base/24H241" "$out/built/$arch" "$tool $arch"; done
  rm -rf "$out/built/x86_64" "$out/built/arm64"
  "$here/basics/sources.sh" "${RUNNER_TEMP:-/tmp}/basics-sources.tar"
fi
[ -f "$here/$tool/sources.txt" ] && for arch in x86_64 arm64; do
  grep -qE "^($arch|universal) " "$here/$tool/sources.txt" || { echo "== $tool $arch: the maker has no build"; continue; }
  "$here/tools/fetch.sh" "$tool" "$arch" || continue
  layer=${RUNNER_TEMP:-/tmp}/layer/$tool-$arch
  if [ "$tool" = playwright ] && [ "$arch" = x86_64 ]; then
    pip install -q --target "${RUNNER_TEMP:-/tmp}/zig" ziglang
    "$here/playwright/stubs.sh" "${RUNNER_TEMP:-/tmp}/zig/ziglang/zig" --have "$here/base/24H241-libraries.txt"
  fi
  if [ "$tool" = java ]; then
    [ -d "${RUNNER_TEMP:-/tmp}/zig" ] || pip install -q --target "${RUNNER_TEMP:-/tmp}/zig" ziglang
    ARCH=${arch/arm64/aarch64} "$here/tools/layer-stubs.sh" java "${RUNNER_TEMP:-/tmp}/zig/ziglang/zig" --have "$here/base/24H241-libraries.txt"
  fi
  [ "$tool" = macports ] && { command -v 7z > /dev/null || sudo apt-get install -qq p7zip-full > /dev/null; "$here/macports/files.sh"; }
  case $tool in firefox|chrome|zed|vscode)
    command -v 7z > /dev/null || sudo apt-get install -qq p7zip-full > /dev/null
    [ -d "${RUNNER_TEMP:-/tmp}/zig" ] || pip install -q --target "${RUNNER_TEMP:-/tmp}/zig" ziglang
    "$here/tools/app-files.sh" "$tool" "${RUNNER_TEMP:-/tmp}/zig/ziglang/zig" --have "$here/base/24H241-libraries.txt" ;;
  esac
  rm -rf "$layer"; mkdir -p "$layer"
  mv "$here/$tool/files" "$layer/files"
  # The recipe's own copy steps, but for the downloads. Scripts that run the tool itself only work in the VM.
  [ "$tool" = cc ] && cp -r "$here/cc/bin" "$here/cc/stubs.sh" "$layer/"
  [ -f "$here/$tool/setup.sh" ] && cp "$here/$tool/setup.sh" "$layer/"
  if [ -f "$layer/files/app.tar" ]; then tar -C "$layer" -xf "$layer/files/app.tar"; rm "$layer/files/app.tar"
  elif [ -f "$here/$tool/install.sh" ]; then
    (cd "$layer" && UVM_DATA=$layer bash "$here/$tool/install.sh") || echo "INSTALL FAILED: $tool $arch"
  fi
  case $tool in cocoapods|fastlane) mkdir -p "$out/rb"; tar -C "$out/rb" -xf "$layer"/files/ruby-*.tar.gz; mv "$out"/rb/* "$out/ruby"; "$here/tools/rbconfig.sh" "$out/ruby"; grep -rn "bin/install" "$out"/ruby/lib/ruby/*/*/rbconfig.rb; rm -rf "$out/rb" "$out/ruby" ;; esac
  if [ ! -f "$here/$tool/install.sh" ] && [ -n "$(ls "$layer/files")" ] && ! ls "$layer"/files/*.gem > /dev/null 2>&1; then
    command -v 7z > /dev/null || sudo apt-get install -qq p7zip-full > /dev/null
    for f in "$layer"/files/*; do "$here/tools/unpack.sh" "$f" "$layer/$(basename "$f").d"; done
    rm -rf "$layer/files"
  fi
  if ls "$layer"/files/*.gem > /dev/null 2>&1; then
    for g in "$layer"/files/*.gem; do n=$layer/gems/$(basename "$g" .gem); mkdir -p "$n"; tar -xOf "$g" data.tar.gz | tar -xz -C "$n"; done
    rm -rf "$layer/files"
  fi
  python3 -I "$here/tools/analyze.py" --json "$out/$tool-$arch.json" "$here/base/24H241" "$layer" "$tool $arch"
  [ "$tool" != java ] || { ls -R "$layer/stubs"; cat "$layer/Contents/Home/bin/java"; grep -ac "allow-dyld-environment-variables" "$layer/Contents/Home/bin/java.bin"; }
  ls -d "$layer"/*.app "$layer"/*.app/Contents/MacOS/* 2> /dev/null
  if [ "$tool" = playwright ]; then for b in "$layer"/browsers/*; do python3 -I "$here/tools/analyze.py" "$here/base/24H241" "$b" "${b##*/} $arch"; done; ls -R "$layer/stubs" 2> /dev/null | head -80; fi
  [ "$tool-$arch" = ruby-x86_64 ] && "$here/ci/cross-gems.sh" "$layer/ruby" rbs:4.4.0 nkf:0.3.0 bigdecimal:4.1.4 json:3.3.2 json:2.21.2 erb:6.1.0 io-console:0.9.6
  [ "$tool-$arch" = chrome-x86_64 ] && "$here/ci/chromium.sh" "$(find "$layer" -type f -name 'Google Chrome Framework')" 0x3725000 0x2c84f60 0x2c85040 0x34e34f0 0x2c854e0
  [ -f "$here/$tool/inspect.sh" ] && [ "$arch" = x86_64 ] && bash "$here/$tool/inspect.sh" "$layer"
  [ "$arch" = x86_64 ] && (cd "$layer" && find . -maxdepth 7 \( -iname 'licen[cs]e*' -o -iname 'copying*' -o -iname 'copyright*' -o -iname 'legal*' \) -type f | awk -F/ '{print NF, $0}' | sort -n | head -8 | cut -d' ' -f2- |
    while read -r f; do echo "LICENCE $tool $f: $(tr -s ' \n\t' ' ' < "$f" | cut -c1-140)"; done)
  (cd "$layer" && find . -maxdepth 2 | sort | head -60) > "$out/$tool-$arch.files"
done
if [ -f "$here/$tool/test.sh" ]; then
  echo "== $tool: test script with this runner's own programs"
  case $tool in
    python) pip install -q uv ;;
    playwright) mkdir -p /tmp/pw && cd /tmp/pw && npm install --silent playwright && npx playwright install --with-deps > /dev/null 2>&1; export NODE_PATH=/tmp/pw/node_modules ;;
    ruby) command -v bundle > /dev/null || sudo gem install --no-document bundler > /dev/null ;;
    cocoapods|fastlane) sudo gem install --no-document "$tool" > /dev/null ;;
  esac
  LIMIT=300 timeout 900 bash "$here/$tool/test.sh"
  if [ "$tool" = homebrew ]; then
    echo "== $tool: the same with its folders as links to another place, as homebrew-setup makes them"
    p=/home/linuxbrew/.linuxbrew; sudo mkdir -p /mnt/brew; sudo chown "$(id -u)" /mnt/brew
    for d in bin etc include lib opt sbin share var Cellar Caskroom Frameworks; do
      [ -d "$p/$d" ] && sudo cp -a "$p/$d" /mnt/brew/ && sudo rm -r "${p:?}/$d"; mkdir -p "/mnt/brew/$d"; sudo ln -sfn "/mnt/brew/$d" "$p/$d"
    done
    ln -sfn "$p/Homebrew/bin/brew" /mnt/brew/bin/brew; LIMIT=300 timeout 900 bash "$here/$tool/test.sh"
  fi
  case $tool in
    node) more="node npm npx" ;; python) more="python3 uv" ;; git) more="git git-lfs" ;; go) more="go cc gcc as ld git" ;;
    rust) more="cargo rustc rustup cc gcc as ld" ;; java) more="java javac jar" ;; cmake) more="cmake ninja ctest cc c++ gcc g++ as ld" ;;
    cc) more="cc c++ gcc g++ ar ranlib as ld" ;; ruby) more="ruby gem bundle cc gcc x86_64-linux-gnu-gcc x86_64-linux-gnu-g++ g++ as ld" ;; cocoapods) more="pod ruby git" ;; fastlane) more="fastlane ruby" ;;
    basics) more="" ;; *) more=- ;;
  esac
  [ "$more" = - ] || { echo "== $tool: the same with bash 3.2 and only the commands that recovery and our basics layer have"; LIMIT=300 "$here/ci/like-recovery.sh" "$here/$tool/test.sh" $more; }
fi
exit 0
