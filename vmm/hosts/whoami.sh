#!/bin/bash
# One line that identifies this Mac and the machine it runs on, as far as it can tell.
hw=$(ioreg -rd1 -c IOPlatformExpertDevice)
val() { echo "$hw" | awk -F'"' -v k="$1" '$2 == k {print $4}'; }
echo "HOST macOS $(sw_vers -productVersion), $(sysctl -n hw.model), serial $(val IOPlatformSerialNumber), UUID $(val IOPlatformUUID)," \
  "booted $(sysctl -n kern.boottime | sed 's/.*} //'), $(sysctl -n machdep.cpu.brand_string), TSC $(sysctl -n machdep.tsc.frequency)," \
  "microcode $(sysctl -n machdep.cpu.microcode_version), MAC $(ifconfig en0 | awk '/ether/ {print $2}'), gateway MAC $(arp -n "$(route -n get default | awk '/gateway/ {print $2}')" | awk '{print $4}')," \
  "public address $(curl -s -m 10 https://api.ipify.org || echo unknown)"
