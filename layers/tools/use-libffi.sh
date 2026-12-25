#!/bin/bash
# use-libffi.sh FOLDER, in the VM: Ruby's fiddle links macOS's libffi, which recovery lacks. Points it to the one of the basics layer instead.
set -euo pipefail
grep -rl /usr/lib/libffi.dylib "$1" --include='*.bundle' | while read -r f; do
  chmod u+w "$f"
  perl -0777 -pe 's{/usr/lib/libffi\.dylib\0\0\0}{\@loader_path/ffi.dylib\0\0}g' "$f" > "$f.new" && cat "$f.new" > "$f" && rm "$f.new"
  ln -sfn /Volumes/basics/lib/libffi.dylib "$(dirname "$f")/ffi.dylib"
  [ "$(uname)" != Darwin ] || codesign -f -s - "$f" 2> /dev/null
  echo "libffi from the basics layer: $f"
done
