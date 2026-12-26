#now
# Ends live 176: signing again found no space in the image.
B=$GITHUB_WORKSPACE/vmm/ci; pkill -f cmd-176.sh; sleep 1; pkill -f "uvmctl.py --vsock vm-"
for d in vm-*; do [ -d "$d" ] && "$B/direct-boot.sh" --stop "$PWD/$d"; done; sleep 2; pgrep -l uvm-vmm; echo stopped
