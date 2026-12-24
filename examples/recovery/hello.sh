#!/bin/bash
echo "hello from macOS $(sw_vers -productVersion) recovery, $(uname -m)"
exit "${1:-0}"
