#!/bin/bash
# Command channel on the serial console, for uvm sessions (ci/recovery-session.sh).
# Host lines: "UVMX ID SEQ BASE64" appends to a payload, "UVMRUN ID TIMEOUT" runs
# it with bash, "UVMPUT ID DEST_BASE64" writes it to a file. The console is
# line-buffered (lines up to 1024 bytes), so the guest acknowledges each line
# with "UVM-K ID SEQ" and the host waits for that before the next one.
# Output lines go out as "UVM-O ID text", then "UVM-END ID rc=N".
d=${UVM_SHELL_DIR:-/tmp/uvm-shell}; mkdir -p "$d"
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
      base64 -D -i "$d/$id.b64" -o "$d/$id.sh" 2>/dev/null || base64 -d < "$d/$id.b64" > "$d/$id.sh"
      rm -f "$d/$id.b64"
      echo "UVM-BEGIN $id"
      echo 124 > "$d/$id.rc"
      { (cd "${UVM_WORK:-/}" && exec /bin/bash "$d/$id.sh") < /dev/null 2>&1; echo $? > "$d/$id.rc"; } |
        while IFS= read -r l; do printf 'UVM-O %s %s\n' "$id" "$l"; done &
      pid=$!
      ( sleep "$t"; pkill -f "$d/$id.sh" ) & killer=$!
      wait $pid
      kill $killer 2>/dev/null
      echo "UVM-END $id rc=$(cat "$d/$id.rc")" ;;
    UVMPUT)
      id=$2; dest=$(printf '%s' "$3" | base64 -D 2>/dev/null || printf '%s' "$3" | base64 -d)
      mkdir -p "$(dirname "$dest")"
      if base64 -D -i "$d/$id.b64" -o "$dest" 2>/dev/null || base64 -d < "$d/$id.b64" > "$dest"; then
        echo "UVM-END $id rc=0 $(wc -c < "$dest") bytes"; else echo "UVM-END $id rc=1"; fi
      rm -f "$d/$id.b64" ;;
    UVMPING) echo "UVM-PONG $2" ;;
  esac
done
echo "UVM-SHELL console closed"
