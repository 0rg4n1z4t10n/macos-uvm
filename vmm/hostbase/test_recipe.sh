#!/bin/bash
# hostbase.sh recipe and from, with a made-up system in place of the Mac's: the same system is accepted, another build or changed files aren't.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir -p "$t"/{bin,guest,root/{bin,sbin,usr/bin,System/Library/CoreServices}}
printf '#!/bin/sh\necho ${FAKE:-24H241}\n' > "$t/bin/sw_vers"; printf '#!/bin/sh\n[ "$2" = ProductVersion ] && echo ${VERSION:-15.8.5} || echo 24H241\n' > "$t/bin/plutil"; chmod +x "$t"/bin/*
echo kernel > "$t/kc"; echo a > "$t/root/bin/a"; echo l > "$t/root/sbin/launchd"; for f in uvm-pid1 uvm-init; do echo $f > "$t/guest/$f"; done
export PATH=$t/bin:$PATH ROOT=$t/root GUEST=$t/guest KERNEL=$t/kc CACHE=$t/cache
from() { local rc=0; "$here/hostbase.sh" from "$t/recipe.json" > "$t/out" 2>&1 || rc=$?; [ $rc = "$1" ] || { echo "$2: exit $rc, not $1"; cat "$t/out"; exit 1; }; }
"$here/hostbase.sh" recipe small > "$t/recipe.json" 2> /dev/null
python3 -c 'import json, sys; r = json.load(open(sys.argv[1])); assert r["kind"] == "host-recipe" and len(r["system"]) == len(r["kernel"]) == 64' "$t/recipe.json"
from 0 "the same Mac"; grep -q '"cache_hashes": "later"' "$(tail -1 "$t/out")/image.json" || { echo "a map doesn't say that its cache is signed in two parts"; exit 1; }
"$here/hostbase.sh" image "$t/image" small > /dev/null; grep -q '"cache_hashes": "later"' "$t/image/image.json" && CACHE_HASHES=code "$here/hostbase.sh" image "$t/code" small > /dev/null && grep -q '"cache_hashes": "code"' "$t/code/image.json" || { echo "an image says how its cache is signed, in two parts by default"; exit 1; }
python3 -c 'import json, sys; p = sys.argv[1]; r = json.load(open(p)); json.dump(r, open(p, "w"), separators=(",", ":"))' "$t/recipe.json"; from 0 "JSON without spaces"
CACHE_HASHES=code from 0 "the signature in one part"
echo other > "$t/guest/uvm-init"; from 0 "other guest programs"
find "$t/root" -exec touch -h -d '2001-02-03' {} +; rm -rf "$CACHE"; from 0 "other times, as on another Mac"
FAKE=24H300 from 3 "another build"
echo other > "$KERNEL"; rm -rf "$CACHE"; from 3 "another kernel"; echo kernel > "$KERNEL"
echo longer > "$t/root/bin/a"; rm -rf "$CACHE"; from 3 "other files"
"$here/base-spec.sh" recovery | grep -q '^skip' && { echo "recovery's own /System/Volumes is left out"; exit 1; }
VERSION=26.0 "$here/hostbase.sh" image "$t/26" small > /dev/null; grep -q '"cache_hashes": "code"' "$t/26/image.json" || { echo "toggles.tsv says one part for 26"; exit 1; }
echo "recipe: ok"
