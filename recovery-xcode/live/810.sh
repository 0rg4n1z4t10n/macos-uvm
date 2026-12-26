# With a network: git, a Swift package from GitHub, and the tools that missed zsh or Instruments' libraries in 802. Our own net and dns go on under launchd.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; JOB="agent net dns" DEMAND=1 "$T/mkmap.sh" allnet cache jobs files | tail -1 | cut -c1-160; "$T/mkmap.sh" xcode xcode | tail -1 | cut -c1-160
export BOOT=allnet NETWORK=1 MEM=6G; cp -c fresh.dmg work.dmg
simvm || { savelogs 810; tail -5 vm/start.log; exit 1; }
g "launchctl list | grep uvm; ifconfig en0 | grep inet; cat /etc/resolv.conf"; g -t 900 /usr/local/uvm/online.sh; savelogs 810; down
