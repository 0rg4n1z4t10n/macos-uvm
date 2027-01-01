#!/bin/bash
# One line about this Mac, for logs that anybody can read: its kind and when it started, which is enough to tell two of GitHub's apart.
# No serial number, hardware UUID, MAC or public address, nor anything made from them.
echo "HOST macOS $(sw_vers -productVersion), $(sysctl -n hw.model), booted $(sysctl -n kern.boottime | sed 's/.*} //')," \
  "$(sysctl -n machdep.cpu.brand_string), TSC $(sysctl -n machdep.tsc.frequency), microcode $(sysctl -n machdep.cpu.microcode_version)"
