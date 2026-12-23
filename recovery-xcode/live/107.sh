#now
cd "$OUT/vm"; tail -25 serial.log | cut -c1-200; wc -l serial.log; tail -12 vmm.err | cut -c1-200; f=$(ls fb/*.ppm 2>/dev/null | tail -1); sips -s format png $f --out $OUT/log/screen.png >/dev/null 2>&1; "$VMM/ci/ocr.sh" $OUT/log/screen.png | head -30
