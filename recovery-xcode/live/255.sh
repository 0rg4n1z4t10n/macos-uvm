#now
cd "$OUT"; date; tail -5 vm/serial.log | cut -c1-200; f=$(ls -t vm/fb/*.ppm | sed -n 1p); sips -s format png -Z 900 $f --out log/fb.png > /dev/null; ls -la log/fb.png $f; ps axo etime,%cpu,rss,command | grep "vmm-core -A" | grep -v "sudo\|grep" | cut -c1-40; grep "vcpu0 exits\|vcpu0 mmio" vm/vmm.err | tail -2 | cut -c1-300
