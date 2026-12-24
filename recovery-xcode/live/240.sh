#now
cd "$OUT"; date; tail -5 vm/serial.log | cut -c1-180; f=$(ls -t vm/fb/*.ppm | head -1); sips -s format png -Z 900 $f --out log/fb.png > /dev/null 2>&1 || python3 -c "print('no sips for ppm')"; ls -la log/fb.png $f; ps axo %cpu,command | grep "vmm-core -A" | grep -v grep | cut -c1-30
"$VMM/ci/vmsh.py" -t 10 'echo hi; uptime'
