# xarsig.sh FILE: a package (xar) whose list of contents is signed, by a chain of certificates that ends in Apple's own root (by its SHA-256). What pkgutil checks, for places where pkgutil can't ask trustd
set -euo pipefail; f=$1; d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
perl -MCompress::Zlib -MDigest::SHA=sha1,sha256,sha512 -MMIME::Base64 -e 'my ($f, $d) = @ARGV; open my $h, "<:raw", $f or die; read $h, my $b, 28; my ($m, $l, undef, $z) = unpack "a4 n n Q>", $b; $m eq "xar!" or die "not a package\n";
  seek $h, $l, 0; read $h, my $t, $z; my $x = uncompress($t) // die "not whole\n"; my $heap = $l + $z; sub at { seek $h, $heap + $_[0], 0; read $h, my $r, $_[1]; $r }
  my ($c) = $x =~ m{<checksum style="(\w+)">} or die "no sum\n"; my $sum = {sha1 => \&sha1, sha256 => \&sha256, sha512 => \&sha512}->{lc $c}->($t); my ($k) = $x =~ m{<checksum style="\w+">(.*?)</checksum>}s; my ($o) = $k =~ m{<offset>(\d+)}; my ($n) = $k =~ m{<size>(\d+)}; at($o, $n) eq $sum or die "the list of contents was changed\n";
  my ($s) = $x =~ m{<signature style="RSA">(.*?)</signature>}s or die "no signature\n"; ($o) = $s =~ m{<offset>(\d+)}; ($n) = $s =~ m{<size>(\d+)}; my $i = 0;
  sub put { open my $w, ">:raw", "$d/$_[0]" or die; print $w $_[1]; close $w } put("sum", $sum); put("sig", at($o, $n)); put("kind", lc $c); put($i++ . ".der", decode_base64($_)) for $s =~ m{<X509Certificate>(.*?)</X509Certificate>}sg; $i >= 2 or die "no chain\n"; put("count", $i)' "$f" "$d"
n=$(cat "$d/count"); for ((i = 0; i < n; i++)); do openssl x509 -inform der -in "$d/$i.der" -out "$d/$i.pem"; done
# Apple's root, and the two authorities for software updates that it signed (2007 and 2011), with which the packages of 10.7 and 10.8 end:
# there the root comes from the Mac's own list of roots, and where there is none, the authority's own sum has to do.
trust=() top=$d/$((n - 1)).pem
case $(openssl dgst -sha256 < "$d/$((n - 1)).der" | sed 's/.* //') in
  b0b1730ecbc7ff4505142c49f1295e6eda6bcaed7e2c68c5be91b5a11001f024) ;;
  420a0c9f7c837835113a0e7f62e6fd5975912ab2200259a8ffae98c6d4a3b1a7 | ae4ba75765a2d91a9f866ee12ab153f8759bc1d129460e7db5ff45fc986f987a) 
    n=$((n + 1)); perl -MDigest::SHA=sha256_hex -e 'local $/; open my $f, "<:raw", $ARGV[0] or exit 1; my $k = <$f>; while ($k =~ /\x30\x82(..)/gs) { my $c = substr $k, $-[0], 4 + unpack "n", $1; if (sha256_hex($c) eq $ARGV[1]) { print $c; exit 0 } } exit 1' \
      "${ROOTS:-/System/Library/Keychains/SystemRootCertificates.keychain}" b0b1730ecbc7ff4505142c49f1295e6eda6bcaed7e2c68c5be91b5a11001f024 > "$d/root.der" && openssl x509 -inform der -in "$d/root.der" -out "$d/root.pem" && top=$d/root.pem || { n=$((n - 1)); trust=(-partial_chain); } ;;
  *) echo "the chain doesn't end in Apple's root"; exit 1 ;;
esac
for ((i = 1; i < n - 1; i++)); do cat "$d/$i.pem"; done > "$d/between.pem"
[ ! -s "$d/between.pem" ] || trust+=(-untrusted "$d/between.pem")
when=$(openssl x509 -in "$d/0.pem" -noout -startdate | cut -d= -f2); at=$(( $(date -u -d "$when" +%s 2> /dev/null || date -j -u -f '%b %e %T %Y %Z' "$when" +%s) + 86400 ))
openssl verify -attime "$at" -CAfile "$top" ${trust[@]+"${trust[@]}"} "$d/0.pem" | grep -q ': OK$' || { openssl verify -attime "$at" -CAfile "$top" ${trust[@]+"${trust[@]}"} "$d/0.pem" 2>&1 | tail -3 | sed 's#.*/##'; echo "the chain doesn't hold"; exit 1; }
openssl x509 -in "$d/0.pem" -noout -pubkey > "$d/key"; openssl pkeyutl -verify -pubin -inkey "$d/key" -pkeyopt "digest:$(cat "$d/kind")" -in "$d/sum" -sigfile "$d/sig" | grep -q Successfully || { echo "the signature doesn't fit"; exit 1; }
echo "signed by Apple: $(openssl x509 -in "$d/0.pem" -noout -subject | sed 's/.*CN *= *//; s#/.*##')"
