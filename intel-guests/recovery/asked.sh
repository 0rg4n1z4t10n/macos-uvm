#!/bin/bash
# asked.sh: which release Apple's recovery service names for the boards that fetch.sh asks for, once with zeros only in the number's place and once with
# the model's code at its end. Only questions, no image; the log holds no number and no token.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. <(sed -n '/^curl() /p; /^random() /p' "$here/fetch.sh")
ask() { # BOARD NUMBER
  local cookie
  cookie=$(curl -A InternetRecovery/1.0 -D - -o /dev/null https://osrecovery.apple.com/ | tr -d '\r' | sed -n 's/^[Ss]et-[Cc]ookie: \(session=[^;]*\).*/\1/p' | head -1)
  printf 'cid=%s\nsn=%s\nbid=%s\nk=%s\nfg=%s\nos=default' "$(random 8)" "$2" "$1" "$(random 32)" "$(random 32)" |
    curl -A InternetRecovery/1.0 -b "$cookie" -H 'Content-Type: text/plain' --data-binary @- https://osrecovery.apple.com/InstallationPayload/RecoveryImage
}
sed -n 's/^  \([0-9.a-z-]*\)) service \(\S*\) \(\S*\) ;;$/\1 \2 \3/p' "$here/fetch.sh" | while read -r version board code; do
  for number in 00000000000000000 "$code"; do
    what=$([ "$number" = 00000000000000000 ] && echo "zeros only" || echo "with the model's code")
    if answer=$(ask "$board" "$number" 2> error); then
      address=$(sed -n 's/^AU: //p' <<< "$answer")
      size=$(curl -A InternetRecovery/1.0 -b "AssetToken=$(sed -n 's/^AT: //p' <<< "$answer")" -I "$address" | tr -d '\r' | sed -n 's/^[Cc]ontent-[Ll]ength: //p')
      echo "$version, $what: ${address#http*://}, $size bytes, fields $(sed -n 's/^\([A-Z]*\): .*/\1/p' <<< "$answer" | tr '\n' ' ')"
    else
      echo "$version, $what: $(head -c 200 error)"
    fi
    [ "$number" != "$code" ] || break
  done
done
rm -f error
