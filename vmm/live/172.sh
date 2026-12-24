#now
# Ends live 171: its image with the signature in two parts doesn't start.
B=$GITHUB_WORKSPACE/vmm/ci; pkill -f cmd-171.sh; sleep 1; pkill -f "uvmctl.py --vsock vm-"
for d in vm-*; do [ -d "$d" ] && "$B/direct-boot.sh" --stop "$PWD/$d"; done; sleep 2; pgrep -l uvm-vmm; echo stopped
