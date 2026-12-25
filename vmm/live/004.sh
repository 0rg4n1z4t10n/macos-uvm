#now
# OpenCore stopped at its menu: press Enter on the serial console.
printf '\r' > vm/stdin; sleep 30
f=$(ls vm/fb/*.ppm 2>/dev/null | sort | tail -1); [ -n "$f" ] && sips -s format png "$f" --out log/screen.png >/dev/null 2>&1 && sips -Z 960 log/screen.png >/dev/null
grep -a "Darwin Kernel\|UVM-" vm/serial.log | tail -5 | cut -c1-160; tail -3 vm/serial.log | cut -c1-200
