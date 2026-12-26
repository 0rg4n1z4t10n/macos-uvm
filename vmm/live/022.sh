#now
# Stop 020 (its no-serial boot stalls at the progress bar); 023 boots that case verbose on screen.
pkill -f cmd-20.sh; pkill -f vm-up.sh; pkill -f vmsh.py; sleep 1; true
