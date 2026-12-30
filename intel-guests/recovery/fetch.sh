#!/bin/bash
# fetch.sh VERSION FILE [full | rest]: Apple's recovery system (BaseSystem.dmg, about 0.5 GB) of an Intel release of macOS, from Apple's own servers, or with
# "full" all of 10.7.5, 10.8.5, 10.10.5 to 10.12.6, 10.13.6, 10.14.6 or 10.15.7 (a package of 4.4 to 7.7 GB), checked by the signature on that package.
# "rest" makes FILE a folder with what else an installer of 10.13 or later has beside its big package, as Apple's own app holds it.
# "VERSION-BUILD" is one of the releases in UVM_ADDRESSES, a file as ../releases-intel.json; UVM_DOWNLOADS is a folder that keeps what came, for the next time.
# 10.13.6, 10.14.6 and 10.15.7 come with Apple's installers, on swscan.apple.com and swcdn.apple.com only; "VERSION-service" and older ones come from its recovery service.
set -euo pipefail
version=$1 file=$2 full=${3:-}
catalog=https://swscan.apple.com/content/catalogs/others/index-10.15-10.14-10.13-10.12-10.11-10.10-10.9-mountainlion-lion-snowleopard-leopard.merged-1.sucatalog
curl() { command curl -fsS --retry 3 --connect-timeout 20 "$@"; }
random() { od -An -N"$1" -tx1 /dev/urandom | tr -d ' \n' | tr a-f A-F; }

# The files come without https, as the certificate there is for another name. The list of the file's pieces has their hashes and Apple's signature,
# made with the key below, which every Mac's firmware has too.
key="C3E748CAD9CD384329E10E25A91E43E1A762FF529ADE578C935BDDF9B13F2179D4855E6FC89E9E29CA12517D17DFA1EDCE0BEBF0EA7B461FFE61D94E2BDF72C1
96F89ACD3536B644064014DAE25A15DB6BB0852ECBD120916318D1CCDEA3C84C92ED743FC176D0BACA920D3FCF3158AFF731F88CE0623182A8ED67E650515F75
745909F07D415F55FC15A35654D118C55A462D37A3ACDA08612F3F3F6571761EFCCBCC299AEE99B3A4FD6212CCFFF5EF37A2C334E871191F7E1C31960E010A54
E86FA3F62E6D6905E1CD57732410A3EB0C6B4DEFDABE9F59BF1618758C751CD56CEF851D1C0EAA1C558E37AC108DA9089863D20E2E7E4BF475EC66FE6B3EFDCF"

pieces() { # FILE is what FILE.pieces, a list with Apple's signature, says that it is
  perl -MDigest::SHA=sha256_hex -MMath::BigInt -e 'my ($file, $list, $key) = @ARGV; local $/; open my $l, "<:raw", $list or die; my $c = <$l>;
    my ($magic, undef, undef, $kind, $sign, undef, $n, $at, $end) = unpack "a4 V C C C C Q< Q< Q<", $c;
    $magic eq "CNKL" && $kind == 1 && $sign == 1 && length $c == $end + 256 && $end == $at + 36 * $n or die "unknown list of pieces\n";
    $key =~ s/\s//g;
    my $made = Math::BigInt->from_hex(unpack "H*", scalar reverse substr $c, $end)->bmodpow(65537, Math::BigInt->from_hex($key));
    my $want = "1" . "ff" x 202 . "00" . "3031300d060960864801650304020105000420" . sha256_hex(substr $c, 0, $end);
    $made->bcmp(Math::BigInt->from_hex($want)) == 0 or die "the list of pieces is not signed by Apple\n";
    open my $f, "<:raw", $file or die;
    for my $i (0 .. $n - 1) { my ($size, $want) = unpack "V H64", substr $c, $at + 36 * $i, 36;
      my $got = ""; { local $/ = \$size; $got = <$f> // "" } length $got == $size && sha256_hex($got) eq $want or die "piece $i is not the one that Apple named\n" }
    eof $f or die "there is more than Apple named\n"' "$file" "$file.pieces" "$key" || { rm -f "$file" "$file.pieces"; return 1; }
  rm -f "$file.pieces"
}

signed() { { pkgutil --check-signature "$file" 2> /dev/null | grep -q 'Status: signed Apple Software'; } || bash "$(dirname "$0")/xarsig.sh" "$file"; }

package() { # FILE is a package signed by Apple, and the disk image in it is the one that was signed. Apple's list of pieces fits neither of the two.
  signed || { echo "fetch.sh: the package is not signed by Apple" >&2; rm -f "$file"; return 1; }
  perl -MDigest::SHA -MCompress::Zlib -e 'open my $f, "<:raw", $ARGV[0] or die; read $f, my $head, 28;
    my ($magic, $long, undef, $packed) = unpack "a4 n n Q>", $head; $magic eq "xar!" or die "not a package\n";
    seek $f, $long, 0; read $f, my $names, $packed; $names = uncompress($names) // die "a package that is not whole\n";
    my ($one) = grep { /<name>InstallESD\.dmg</ } split /<file /, $names or die "a package without a disk image\n";
    my ($at) = $one =~ /<offset>(\d+)</; my ($left) = $one =~ /<length>(\d+)</; my ($kind, $want) = $one =~ /<archived-checksum style="sha(\d+)">(\w+)</i or die "a package without sums\n";
    my $sum = Digest::SHA->new($kind); seek $f, $long + $packed + $at, 0;
    while ($left) { my $n = read $f, my $d, $left < 1 << 22 ? $left : 1 << 22 or last; $sum->add($d); $left -= $n }
    $left == 0 && lc $sum->hexdigest eq lc $want or die "the disk image is not the one that was signed\n"' "$file" || { rm -f "$file"; return 1; }
}

service() { # BOARD END_OF_THE_SERIAL
  local cookie answer
  cookie=$(curl -A InternetRecovery/1.0 -D - -o /dev/null https://osrecovery.apple.com/ | tr -d '\r' | sed -n 's/^[Ss]et-[Cc]ookie: \(session=[^;]*\).*/\1/p' | head -1)
  answer=$(printf 'cid=%s\nsn=%s\nbid=%s\nk=%s\nfg=%s\nos=default' "$(random 8)" "$2" "$1" "$(random 32)" "$(random 32)" |
    curl -A InternetRecovery/1.0 -b "$cookie" -H 'Content-Type: text/plain' --data-binary @- https://osrecovery.apple.com/InstallationPayload/RecoveryImage)
  given() { sed -n "s/^$1: //p" <<< "$answer"; }
  curl -A InternetRecovery/1.0 -b "AssetToken=$(given CT)" -o "$file.pieces" "$(given CU)"
  curl -A InternetRecovery/1.0 -b "AssetToken=$(given AT)" -o "$file" "$(given AU)"
  pieces
}

rest() { # ADDRESS of the installer's BaseSystem.dmg or InstallESDDmg.pkg
  local to=$file name
  rm -rf "${to:?}"; mkdir -p "$to"
  for name in BaseSystem AppleDiagnostics; do
    file=$to/$name.dmg
    command curl -fsS --connect-timeout 20 --retry 10 --retry-all-errors -C - -o "$file" "${1%/*}/$name.dmg"
    curl -o "$to/$name.chunklist" "${1%/*}/$name.chunklist"; cp "$to/$name.chunklist" "$file.pieces"
    pieces
  done
  curl -o "$to/OSInstall.mpkg" "${1%/*}/OSInstall.mpkg"
  file=$to/OSInstall.mpkg
  signed || { echo "fetch.sh: OSInstall.mpkg is not signed by Apple" >&2; return 1; }
  # In Apple's app the big package is unpacked, and the list of what is there says so.
  curl "${1%/*}/InstallInfo.plist" | perl -0777 -pe 's{<key>chunklistURL</key>\s*<string>InstallESDDmg\.chunklist</string>\s*}{}; s{<key>chunklistid</key>\s*<string>com\.apple\.chunklist\.InstallESDDmg</string>\s*}{};
    s/InstallESDDmg\.pkg/InstallESD.dmg/; s/com\.apple\.pkg\.InstallESDDmg/com.apple.dmg.InstallESD/' > "$to/InstallInfo.plist"
  grep -q '<string>InstallESD.dmg<' "$to/InstallInfo.plist"
}

installer() { # NAME_OF_THE_RELEASE
  local product
  curl --compressed -o "$file.catalog" "$catalog"
  perl -0777 -ne 'while (m{<dict>(?:(?!</?dict>).|<dict>(?:(?!</?dict>).|<dict>(?:(?!</?dict>).)*</dict>)*</dict>)*</dict>}sg) {
    my $p = $&; my ($b) = $p =~ m{<string>(https?://swcdn\.apple\.com/\S+/BaseSystem\.dmg)</string>} or next; my ($d) = $p =~ m{<string>(https?://swcdn\.apple\.com/\S+\.smd)</string>} or next; print "$b $d\n" }' "$file.catalog" |
  while read -r image about; do
    curl -o "$file.about" "${about/#http:/https:}" || continue
    if grep -A1 '<key>CFBundleShortVersionString</key>' "$file.about" | grep -q "<string>$1</string>"; then echo "${image/#http:/https:}"; fi
  done | tail -1 > "$file.where"
  product=$(cat "$file.where")
  rm -f "$file.catalog" "$file.about" "$file.where"
  [ -n "$product" ] || { echo "fetch.sh: Apple's list has no $1" >&2; return 1; }
  [ "$full" != rest ] || { rest "$product"; return; }
  [ -n "$full" ] || { curl -o "$file" "$product"; return; }
  command curl -fsS --connect-timeout 20 --retry 10 --retry-all-errors -C - -o "$file" "${product/BaseSystem.dmg/InstallESDDmg.pkg}"
  package
}

# Apple's support pages have the installers of 10.7 (106383), 10.8 (106387) and 10.10 to 10.12 (102662) as a disk image with the package in it.
image() { # ADDRESS without its end
  local tool=./recovery; [ -x "$(dirname "$0")/recovery" ] && tool=$(dirname "$0")/recovery
  command curl -fsS --connect-timeout 20 --retry 10 --retry-all-errors -C - -o "$file.dmg" "https://updates.cdn-apple.com/$1.dmg"
  "$tool" disk "$file.dmg" "$file.disk" && rm "$file.dmg" && "$tool" file "$file.disk" "${1##*/}.pkg" "$file" && rm "$file.disk"
  package
}

# A part of Apple's update to 10.6.8, as its Software Update gives it.
update() { # NAME
  command curl -fsS --connect-timeout 20 --retry 10 --retry-all-errors -C - -o "$file" \
    "https://swcdn.apple.com/content/downloads/49/43/041-98179-A_LECWR24EMQ/2dml09vesnhzp7lgix8nrewu5moiymbfw8/$1.pkg"
  bash "$(dirname "$0")/xarsig.sh" "$file" || { echo "fetch.sh: the package is not signed by Apple" >&2; rm -f "$file"; return 1; }
}

kept=${UVM_DOWNLOADS:+$UVM_DOWNLOADS/$version${full:+-full}}
[ "$full" != rest ] || kept=
keep() { [ -z "$kept" ] || { cp -c "$file" "$kept.part" 2> /dev/null || cp "$file" "$kept.part"; mv "$kept.part" "$kept"; }; }
[ -z "$kept" ] || [ ! -s "$kept" ] || { cp -c "$kept" "$file" 2> /dev/null || cp "$kept" "$file"; touch "$kept"; exit 0; }

# FROM|ADDRESS|SHA256|BYTES|AT|LENGTH|MEMBER for a release and its build in the list of releases. The addresses are Apple's; the sums were made of files that Apple's own list of pieces fits.
listed() {
  perl -MJSON::PP -e 'my ($file, $version, $build, $kind) = @ARGV; local $/; open my $f, "<", $file or die; for my $r (@{decode_json(<$f>)->{releases}}) {
    next unless $r->{version} eq $version && $r->{build} eq $build; my $h = $r->{$kind}; print join("|", map { $_ // "" } @$h{qw(from address hash bytes at length member)}), "\n"; last }' "${UVM_ADDRESSES:?}" "${version%%-*}" "${version#*-}" "$([ -n "$full" ] && echo full || echo recovery)"
}
get() { command curl -fsS --connect-timeout 20 --retry 10 --retry-all-errors -C - -o "$1" "$2"; }
same() { [ "$(shasum -a 256 "$file" | cut -d' ' -f1)" = "$1" ] || { echo "fetch.sh: not the file that Apple had" >&2; rm -f "$file"; return 1; }; }

# Apple's updates from 10.13 on bring the whole recovery system of their release, a disk image in one of their packages. Of an update of several GB only the end, which says where what is,
# and the half GB with that disk image are asked for: LENGTH bytes of the update's own disk, from AT on.
from_update() { # ADDRESS BYTES AT LENGTH, or ADDRESS MEMBER for a package that isn't in a disk image
  local tool=./recovery part=$file.part xml; [ -x "$(dirname "$0")/recovery" ] && tool=$(dirname "$0")/recovery
  tool=$(cd "$(dirname "$tool")" && pwd)/recovery
  rm -rf "$part"; mkdir "$part"
  if [ $# = 2 ]; then
    get "$part/got" "$1"
    (cd "$part" && xar -xf got "$2" && mv "$2" inner && rm got)
  else
    piece() { # ADDRESS FIRST LAST: those bytes of it, at their place in got
      command curl -fsS --connect-timeout 20 --retry 10 --retry-all-errors -r "$2-$3" -o "$part/piece" "$1"
      [ "$(wc -c < "$part/piece")" -eq $(($3 - $2 + 1)) ] || { echo "fetch.sh: Apple's server doesn't give parts of the file" >&2; return 1; }
      perl -e 'my ($to, $at, $from) = @ARGV; open my $t, "+<:raw", $to or die; open my $f, "<:raw", $from or die; seek $t, $at, 0; while (read $f, my $d, 1 << 20) { print $t $d or die } close $t or die' "$part/got" "$2" "$part/piece"
      rm "$part/piece"
    }
    perl -e 'open my $t, ">", $ARGV[0] or die; truncate $t, $ARGV[1] or die' "$part/got" "$2"
    piece "$1" $(($2 - 512)) $(($2 - 1))
    xml=$(perl -e 'open my $f, "<:raw", $ARGV[0] or die; seek $f, -512, 2; read $f, my $k, 512; my ($at, $n) = unpack "x216 Q> Q>", $k; print $at, " ", $at + $n - 1' "$part/got")
    piece "$1" $xml
    piece "$1" $("$tool" where "$part/got" "$3" "$4")
    "$tool" cut "$part/got" "$3" "$4" "$part/inner"; rm "$part/got"
  fi
  "$tool" disk "$part/inner" "$part/disk" > /dev/null; "$tool" file "$part/disk" BaseSystem.dmg "$file"
  rm -rf "$part"
}
case $version in *-[0-9]*)
  IFS='|' read -r from address sum bytes at length member <<< "$(listed)"
  case $address in '' | https://*) ;; *) address=https://updates.cdn-apple.com/$address ;; esac
  case ${from:-none} in
    none) echo "fetch.sh: Apple doesn't offer $version" >&2; exit 2 ;;
    service) version=${version%%-*} ;;
    *)
      [[ $address == https://swcdn.apple.com/* || $address == https://updates.cdn-apple.com/* ]] || { echo "fetch.sh: no address of Apple's for $version" >&2; exit 2; }
      if [ "$full" = rest ]; then [[ $address == https://swcdn.apple.com/* ]]; rest "$address"
      elif [[ $address == *.dmg && -n $full ]]; then address=${address#https://updates.cdn-apple.com/}; image "${address%.dmg}"
      elif [ -n "$full" ]; then get "$file" "$address"; package
      elif [ "$from" = update ]; then
        if [[ $address == *.pkg ]]; then from_update "$address" "$member"; else from_update "$address" "$bytes" "${at:?}" "${length:?}"; fi
        same "$sum"
      else get "$file" "$address"; same "$sum"; fi
      keep; exit ;;
  esac ;;
esac

# The service answers with the release that a model came with, by the board and the model's code at the end of a number that is zeros otherwise and no Mac's.
# With zeros only it gives the newest one for that board (asked.sh).
case $version$full in
  10.6.8-update) update SUBaseSystemCombo10.6.8 ;;
  10.7.5full) image 2021/macos/041-7683-20210614-E610947E-C7CE-46EB-8860-D26D71F0D3EA/InstallMacOSX ;;
  10.8.5full) image 2021/macos/031-0627-20210614-90D11F33-1A65-42DD-BBEA-E1D9F43A6B3F/InstallMacOSX ;;
  10.10.5full) image 2019/cert/061-41343-20191023-02465f92-3ab5-4c92-bfe2-b725447a070d/InstallMacOSX ;;
  10.11.6full) image 2019/cert/061-41424-20191024-218af9ec-cf50-4516-9011-228c78eda3d2/InstallMacOSX ;;
  10.12.6full) image 2019/cert/061-39476-20191023-48f365f4-0015-4c41-9f44-39d3d2aca067/InstallOS ;;
  10.7.5) service Mac-C3EC7CD22292981F 00000000000F0HM00 ;;
  10.8.5) service Mac-7DF2A3B5E5D671ED 00000000000F65100 ;;
  10.9.5) service Mac-F60DEB81FF30ACF6 00000000000FNN100 ;;
  10.10.5) service Mac-E43C1C25D4880AD6 00000000000GDVW00 ;;
  10.11.6) service Mac-FFE5EF870D7BA81A 00000000000GQRX00 ;;
  10.12.6) service Mac-77F17D7DA9285301 00000000000J0DX00 ;;
  10.15.7-service) service Mac-00BE6ED71E35EB86 00000000000000000 ;;
  10.13.6 | 10.14.6 | 10.15.7 | 10.13.6full | 10.14.6full | 10.15.7full | 10.14.6rest | 10.15.7rest) installer "$version" ;;
  *) echo "fetch.sh: no address for macOS $version" >&2; exit 2 ;;
esac
keep
