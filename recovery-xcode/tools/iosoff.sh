#!/bin/bash
# iosoff.sh JOBS: those of iOS's services in JOBS (one a line) that no test needs: in ios-off.txt or ios-off-more.txt and not in
# ios-keep.txt, whose clients call them without end (dmd, geod, navd) or wait for them before the Simulator says that iOS is up (nanoregistryd).
T=$(cd "$(dirname "$0")" && pwd); cat "$T/ios-off.txt" "$T/ios-off-more.txt" | grep -v '^$' | grep -E -f - "$1" | grep -vE -f "$T/ios-keep.txt"
