#!/bin/bash
# fetch.sh VERSION FILE: Apple's recovery system (BaseSystem.dmg, about 0.5 GB) of an Intel release of macOS, from Apple's own servers.
# 10.13.6, 10.14.6 and 10.15.7 come with Apple's installers on swcdn.apple.com; "VERSION-service" and older ones come from its recovery service.
set -euo pipefail
version=$1 file=$2
catalog=https://swscan.apple.com/content/catalogs/others/index-10.15-10.14-10.13-10.12-10.11-10.10-10.9-mountainlion-lion-snowleopard-leopard.merged-1.sucatalog
curl() { command curl -fsS --retry 3 --connect-timeout 20 "$@"; }
random() { od -An -N"$1" -tx1 /dev/urandom | tr -d ' \n' | tr a-f A-F; }

# The files come without https, as the certificate there is for another name. The answer, which came with it, has the hash of the list of the file's
# pieces, and the list has theirs.
service() { # BOARD END_OF_THE_SERIAL
  local cookie answer url
  cookie=$(curl -A InternetRecovery/1.0 -D - -o /dev/null https://osrecovery.apple.com/ | tr -d '\r' | sed -n 's/^[Ss]et-[Cc]ookie: \(session=[^;]*\).*/\1/p' | head -1)
  answer=$(printf 'cid=%s\nsn=%s\nbid=%s\nk=%s\nfg=%s\nos=default' "$(random 8)" "$2" "$1" "$(random 32)" "$(random 32)" |
    curl -A InternetRecovery/1.0 -b "$cookie" -H 'Content-Type: text/plain' --data-binary @- https://osrecovery.apple.com/InstallationPayload/RecoveryImage)
  given() { sed -n "s/^$1: //p" <<< "$answer"; }
  curl -A InternetRecovery/1.0 -b "AssetToken=$(given CT)" -o "$file.pieces" "$(given CU)"
  curl -A InternetRecovery/1.0 -b "AssetToken=$(given AT)" -o "$file" "$(given AU)"
  url=$(given CH)
  perl -MDigest::SHA=sha256_hex -e 'my ($file, $list, $hash) = @ARGV; local $/; open my $l, "<:raw", $list or die; my $c = <$l>;
    lc $hash eq sha256_hex($c) or die "the list of pieces is not the one that Apple named\n";
    my ($magic, undef, undef, $kind, undef, undef, $n, $at) = unpack "a4 V C C C C Q< Q<", $c;
    $magic eq "CNKL" && $kind == 1 or die "unknown list of pieces\n";
    open my $f, "<:raw", $file or die;
    for my $i (0 .. $n - 1) { my ($size, $want) = unpack "V H64", substr $c, $at + 36 * $i, 36;
      my $got = ""; { local $/ = \$size; $got = <$f> // "" } length $got == $size && sha256_hex($got) eq $want or die "piece $i is not the one that Apple named\n" }
    eof $f or die "there is more than Apple named\n"' "$file" "$file.pieces" "$url" || { rm -f "$file" "$file.pieces"; return 1; }
  rm -f "$file.pieces"
}

installer() { # NAME_OF_THE_RELEASE
  local product
  curl --compressed -o "$file.catalog" "$catalog"
  perl -0777 -ne 'while (m{<dict>(?:(?!</?dict>).|<dict>(?:(?!</?dict>).|<dict>(?:(?!</?dict>).)*</dict>)*</dict>)*</dict>}sg) {
    my $p = $&; my ($b) = $p =~ m{<string>(\S+/BaseSystem\.dmg)</string>} or next; my ($d) = $p =~ m{<string>(\S+English\.dist)</string>} or next; print "$b $d\n" }' "$file.catalog" |
  while read -r image about; do
    curl -o "$file.about" "${about/#http:/https:}" || continue
    if grep -A1 '<key>VERSION</key>' "$file.about" | grep -q "<string>$1</string>"; then echo "${image/#http:/https:}"; fi
  done | tail -1 > "$file.where"
  product=$(cat "$file.where")
  rm -f "$file.catalog" "$file.about" "$file.where"
  [ -n "$product" ] || { echo "fetch.sh: Apple's list has no $1" >&2; return 1; }
  curl -o "$file" "$product"
}

case $version in
  10.9.5) service Mac-F60DEB81FF30ACF6 00000000000FNN100 ;;
  10.10.5) service Mac-E43C1C25D4880AD6 00000000000GDVW00 ;;
  10.11.6) service Mac-FFE5EF870D7BA81A 00000000000GQRX00 ;;
  10.12.6) service Mac-77F17D7DA9285301 00000000000J0DX00 ;;
  10.15.7-service) service Mac-00BE6ED71E35EB86 00000000000000000 ;;
  10.13.6 | 10.14.6 | 10.15.7) installer "$version" ;;
  *) echo "fetch.sh: no address for macOS $version" >&2; exit 2 ;;
esac
