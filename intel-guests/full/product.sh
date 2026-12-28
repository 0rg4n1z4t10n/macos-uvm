#!/bin/bash
# product.sh VERSION: the files of Apple's full installer of an Intel release (10.13.6 to 10.15.7) in its list, one line each: size, address.
set -euo pipefail
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
curl -fsS --retry 3 --compressed -o "$work/catalog" https://swscan.apple.com/content/catalogs/others/index-10.15-10.14-10.13-10.12-10.11-10.10-10.9-mountainlion-lion-snowleopard-leopard.merged-1.sucatalog
python3 - "$1" "$work/catalog" <<'P'
import plistlib, re, sys, urllib.request
found = []
for name, p in plistlib.load(open(sys.argv[2], 'rb'))['Products'].items():
    files = [f['URL'] for f in p.get('Packages', [])]
    about = p.get('ServerMetadataURL')
    if about and any(f.endswith('/InstallESDDmg.pkg') for f in files):
        try:
            with urllib.request.urlopen(re.sub('^http:', 'https:', about), timeout=60) as r:
                version = plistlib.loads(r.read()).get('CFBundleShortVersionString')
        except OSError as e:
            print(f'product.sh: {name}: {e}', file=sys.stderr)
            continue
        if version == sys.argv[1]:
            found.append((p['PostDate'], p['Packages']))
if not found:
    sys.exit('product.sh: no full installer of ' + sys.argv[1])
for f in max(found, key=lambda x: x[0])[1]:
    print(f['Size'], f['URL'])
P
