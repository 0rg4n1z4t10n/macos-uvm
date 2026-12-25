#now
# What the screen shows during 002's boot.
ls vm/fb | tail -3; f=$(ls vm/fb/*.ppm 2>/dev/null | sort | tail -1); [ -n "$f" ] && sips -s format png "$f" --out log/screen.png >/dev/null 2>&1 && sips -Z 960 log/screen.png >/dev/null
grep -a "UVM-" vm/serial.log | tail -5; tail -3 vm/serial.log | cut -c1-200; tail -4 vm/vmm.err | cut -c1-200
