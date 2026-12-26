#now
# Ends live 189: each VM killed left the shared layer unclean, which macOS then refuses.
B=$GITHUB_WORKSPACE/vmm/ci; pkill -f cmd-189.sh; sleep 1; pkill -f "uvmctl.py --vsock vm-"
for d in vm-*; do [ -d "$d" ] && "$B/direct-boot.sh" --stop "$PWD/$d"; done; sudo pkill -f build/hostfs; sleep 2; pgrep -l uvm-vmm
m=$(mount | awk -v p="$PWD/mnt" '$3 == p {print $1}'); [ -z "$m" ] || { sudo umount "$PWD/mnt"; hdiutil detach "$(echo "$m" | sed 's/s[0-9]*$//')" > /dev/null; }; echo stopped
