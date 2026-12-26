#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
perl -e 'print "line $_\n" for 1..20000' > t.txt
for p in "gzip gz" "bzip2 bz2" "xz xz" "zstd zst"; do
  set -- $p
  check "$1" bash -c "$1 -k -f t.txt && $1 -dc t.txt.$2 | cmp - t.txt"
  check "tar-$2" bash -c "tar -cf t.tar.$2 --use-compress-program $1 t.txt 2> /dev/null || tar -cf - t.txt | $1 -c > t.tar.$2; tar -tf t.tar.$2"
done
check zip bash -c 'zip -q t.zip t.txt && unzip -p t.zip | cmp - t.txt'
printf 'all: a b\n\t@echo made\na b: ; @touch $@\n' > Makefile
same make made make -j4
mkdir -p from/x && cp t.txt from/x/
check rsync bash -c 'rsync -a from/ to/ && cmp to/x/t.txt t.txt'
same base64 'a b' bash -c 'printf "a b" | base64 | base64 --decode'
check diff bash -c 'cp t.txt u.txt; echo more >> u.txt; diff -u t.txt u.txt > d.patch; cp t.txt v.txt && patch -s v.txt d.patch && cmp u.txt v.txt'
check links bash -c 'ln -sf t.txt l && [ "$(readlink l)" = t.txt ] && [ "$(realpath l)" = "$(realpath t.txt)" ]'
check install bash -c 'install -d inst/x && install -m 755 t.txt inst/x/ && [ -x inst/x/t.txt ]'
same timeout 124 bash -c 'timeout 1 sleep 5; echo $?'
check du bash -c '[ "$(du -sk from | cut -f1)" -gt 100 ]'
same sha256sum "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  -" bash -c 'printf abc | sha256sum'
same shasum "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  -" bash -c 'printf abc | shasum -a 256'
check shasum-c bash -c 'shasum -a 256 t.txt > sums && shasum -a 256 -c sums'
same xcode-select "/usr status 0" bash -c 'echo "$(DEVELOPER_DIR=/usr xcode-select -p) status $?"'
[ "$(id -u)" = 0 ] && same sudo 0 sudo -E id -u
finish
