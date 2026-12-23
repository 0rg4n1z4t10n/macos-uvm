#!/bin/bash
# OCR every PNG under the given directories (or files) into the log.
here=$(cd "$(dirname "$0")" && pwd)
bin=${TMPDIR:-/tmp}/uvm-ocr
[ -x "$bin" ] || swiftc -O -o "$bin" "$here/../tools/ocr.swift" -framework Vision >/dev/null 2>&1 || { echo "ocr: build failed"; exit 0; }
files=()
for a in "$@"; do
  if [ -d "$a" ]; then while IFS= read -r f; do files+=("$f"); done < <(find "$a" -name '*.png' | sort); else files+=("$a"); fi
done
[ ${#files[@]} -gt 0 ] && "$bin" "${files[@]}" | awk '/^== / {print; next} !seen[$0]++'
