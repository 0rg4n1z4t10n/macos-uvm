# xarsig.sh FILE: a package (xar) whose list of contents is signed, by a chain of certificates that ends in Apple's own root (by its SHA-256). What pkgutil checks, for places where pkgutil can't ask trustd
set -euo pipefail; f=$1; d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
perl -MCompress::Zlib -MDigest::SHA=sha1,sha256,sha512 -MMIME::Base64 -e 'my ($f, $d) = @ARGV; open my $h, "<:raw", $f or die; read $h, my $b, 28; my ($m, $l, undef, $z) = unpack "a4 n n Q>", $b; $m eq "xar!" or die "not a package\n";
  seek $h, $l, 0; read $h, my $t, $z; my $x = uncompress($t) // die "not whole\n"; my $heap = $l + $z; sub at { seek $h, $heap + $_[0], 0; read $h, my $r, $_[1]; $r }
  my ($c) = $x =~ m{<checksum style="(\w+)">} or die "no sum\n"; my $sum = {sha1 => \&sha1, sha256 => \&sha256, sha512 => \&sha512}->{lc $c}->($t); my ($k) = $x =~ m{<checksum style="\w+">(.*?)</checksum>}s; my ($o) = $k =~ m{<offset>(\d+)}; my ($n) = $k =~ m{<size>(\d+)}; at($o, $n) eq $sum or die "the list of contents was changed\n";
  my ($s) = $x =~ m{<signature style="RSA">(.*?)</signature>}s or die "no signature\n"; ($o) = $s =~ m{<offset>(\d+)}; ($n) = $s =~ m{<size>(\d+)}; my $i = 0;
  sub put { open my $w, ">:raw", "$d/$_[0]" or die; print $w $_[1]; close $w } put("sum", $sum); put("sig", at($o, $n)); put("kind", lc $c); put($i++ . ".der", decode_base64($_)) for $s =~ m{<X509Certificate>(.*?)</X509Certificate>}sg; $i >= 2 or die "no chain\n"; put("count", $i)' "$f" "$d"
n=$(cat "$d/count"); for ((i = 0; i < n; i++)); do openssl x509 -inform der -in "$d/$i.der" -out "$d/$i.pem"; done
[ "$(openssl dgst -sha256 < "$d/$((n - 1)).der" | sed 's/.* //')" = b0b1730ecbc7ff4505142c49f1295e6eda6bcaed7e2c68c5be91b5a11001f024 ] || { echo "the chain doesn't end in Apple's root"; exit 1; }
for ((i = 1; i < n - 1; i++)); do cat "$d/$i.pem"; done > "$d/between.pem"
when=$(openssl x509 -in "$d/0.pem" -noout -startdate | cut -d= -f2); at=$(( $(date -u -d "$when" +%s 2> /dev/null || date -j -u -f '%b %e %T %Y %Z' "$when" +%s) + 86400 ))
openssl verify -attime "$at" -CAfile "$d/$((n - 1)).pem" -untrusted "$d/between.pem" "$d/0.pem" | grep -q ': OK$' || { openssl verify -attime "$at" -CAfile "$d/$((n - 1)).pem" -untrusted "$d/between.pem" "$d/0.pem" 2>&1 | tail -3 | sed 's#.*/##'; echo "the chain doesn't hold"; exit 1; }
openssl x509 -in "$d/0.pem" -noout -pubkey > "$d/key"; openssl pkeyutl -verify -pubin -inkey "$d/key" -pkeyopt "digest:$(cat "$d/kind")" -in "$d/sum" -sigfile "$d/sig" | grep -q Successfully || { echo "the signature doesn't fit"; exit 1; }
echo "signed by Apple: $(openssl x509 -in "$d/0.pem" -noout -subject | sed 's/.*CN *= *//; s#/.*##')"
