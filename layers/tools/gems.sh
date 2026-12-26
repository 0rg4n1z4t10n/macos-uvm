#!/bin/bash
# In the VM: Ruby and the gems of files/ into the layer, each pinned by its checksum in sources.txt. gems.sh NAME PROGRAM...
# The compiler is only there for the gems' few C parts and is taken out again.
set -euo pipefail
name=$1; shift
cd "$UVM_DATA"
mkdir t cc; tar -xf files/ruby-*.tar.gz -C t
bin=$(find t -path '*/bin/ruby' | head -1)
mv "$(dirname "$(dirname "$bin")")" ruby; rm -rf t
"${BASH_SOURCE[0]%/*}/rbconfig.sh" ruby
"${BASH_SOURCE[0]%/*}/use-libffi.sh" ruby
mv cc-bin cc/bin; mv stubs.sh cc/; mkdir cc/files; mv files/ziglang-*.whl cc/files/
(cd cc && CC_SEED=0 UVM_DATA=$PWD bash ../cc-install.sh)
mkdir -p state bin
export PATH=$PWD/ruby/bin:$PWD/cc/bin:$PWD/make-bin:$PATH UVM_STATE=$PWD/state CC=$PWD/cc/bin/cc CXX=$PWD/cc/bin/c++ HOME=$PWD/state
ruby/bin/gem install --local --force --ignore-dependencies --no-document files/*.gem || { find ruby state -name mkmf.log | while read -r f; do echo "== $f"; head -c 5000 "$f"; done; exit 1; }
for p in "$@"; do
  printf '#!/bin/bash\nexport LANG=${LANG:-en_US.UTF-8} LC_ALL=${LC_ALL:-en_US.UTF-8}\nexec /Volumes/%s/ruby/bin/ruby /Volumes/%s/ruby/bin/%s "$@"\n' "$name" "$name" "$p" > "bin/$p"
done
chmod 755 bin/*
rm -rf cc make-bin state files cc-install.sh ruby/lib/ruby/gems/*/cache
