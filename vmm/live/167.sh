# The network from the first command on, for the other scripts.
net() { # as soon as a command runs: address, name found, web answer, on the host's clock and by the kernel's
  guest "$1" '/usr/local/uvm/lookup -t github.com & until [ -s /var/run/uvm-net.txt ]; do sleep 0.02; done; echo address; wait' 2> /dev/null | python3 -c '
import sys, time
t0, tag = float(open("vm-%s/t0" % sys.argv[1]).read()), sys.argv[1]
print("NET", tag, " ".join("%s %.2f" % (l.strip().replace(" ", "_"), time.time() - t0) for l in iter(sys.stdin.readline, "")))' "$1" | tee -a log/net.txt
}
