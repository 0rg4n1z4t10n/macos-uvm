#!/bin/bash
# Command channel on the serial console, for uvm sessions (ci/recovery-session.sh).
# Host lines: "UVMX ID SEQ BASE64" appends to a payload, "UVMRUN ID TIMEOUT" runs
# it with bash, "UVMPUT ID DEST_BASE64" writes it to a file. The console is
# line-buffered (lines up to 1024 bytes), so the guest acknowledges each line
# with "UVM-K ID SEQ" and the host waits for that before the next one.
# Output lines go out as "UVM-O ID text", then "UVM-END ID rc=N".
d=${UVM_SHELL_DIR:-/tmp/uvm-shell}; mkdir -p "$d"
# recoveryOS has neither base64 nor perl's MIME::Base64: decode through unpack("u")
unb64() {
  perl -0777 -ne 'tr|A-Za-z0-9+/||cd; tr|A-Za-z0-9+/| -_|; binmode STDOUT;
    for ($i = 0; $i < length; $i += 60) { $c = substr($_, $i, 60); print unpack("u", chr(32 + int(length($c) * 3 / 4)) . $c) }'
}
killtree() {
  local c
  for c in $(ps -axo pid=,ppid= | awk -v p="$1" '$2 == p {print $1}'); do killtree "$c" "$2"; done
  kill "-$2" "$1" 2>/dev/null
}
con=${UVM_CONSOLE:-/dev/console}
stty -echo -onlcr < "$con" 2>/dev/null
exec 3< "$con"
echo "UVM-SHELL ready (bash $BASH_VERSION, pid $$)"
while IFS= read -r line <&3; do
  set -- $line
  case $1 in
    UVMX) printf '%s' "$4" >> "$d/$2.b64"; echo "UVM-K $2 $3" ;;
    UVMRUN)
      id=$2; t=${3:-600}
      unb64 < "$d/$id.b64" > "$d/$id.sh"
      rm -f "$d/$id.b64"
      echo "UVM-BEGIN $id"
      echo 124 > "$d/$id.rc"
      w=/tmp; for v in /Volumes/*; do [ -e "$v/uvm-session" ] && mkdir -p "$v/work" 2>/dev/null && w=$v/work; done
      { (cd "$w" && HOME=$w TMPDIR=$w/ exec /bin/bash -c 'echo $$ > "$1"; exec /bin/bash "$2"' - "$d/$id.pid" "$d/$id.sh") < /dev/null 2>&1; echo $? > "$d/$id.rc"; } |
        while IFS= read -r l; do printf 'UVM-O %s %s\n' "$id" "$l"; done &
      pid=$!
      ( sleep "$t"; p=$(cat "$d/$id.pid"); killtree "$p" TERM; sleep 3; killtree "$p" KILL ) 2>/dev/null & killer=$!; disown $killer
      wait $pid
      kill $killer 2>/dev/null
      echo "UVM-END $id rc=$(cat "$d/$id.rc")" ;;
    UVMPUT)
      id=$2; dest=$(printf '%s' "$3" | unb64)
      mkdir -p "$(dirname "$dest")"
      if unb64 < "$d/$id.b64" > "$dest"; then
        echo "UVM-END $id rc=0 $(wc -c < "$dest") bytes"; else echo "UVM-END $id rc=1"; fi
      rm -f "$d/$id.b64" ;;
    UVMPING) echo "UVM-PONG $2" ;;
  esac
done
echo "UVM-SHELL console closed"
