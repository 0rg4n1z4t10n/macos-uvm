#now
f=$(ls vm/fb/*.ppm | sort | tail -1); echo "$f"; sips -s format png "$f" --out log/screen-now.png >/dev/null 2>&1; sips -Z 1280 log/screen-now.png >/dev/null
tail -5 vm/serial.log | cut -c1-200
