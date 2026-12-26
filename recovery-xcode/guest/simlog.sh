#!/bin/bash
# In the VM, as the iPhone's user: why iOS ended the test's programs in the last 15 minutes, by its own log.
S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
$S spawn booted log show --style compact --last 15m --predicate '(eventMessage CONTAINS[c] "watchdog" OR eventMessage CONTAINS[c] "terminat" OR eventMessage CONTAINS "0x8badf00d" OR eventMessage CONTAINS[c] "SIGKILL") AND eventMessage CONTAINS[c] "probe"' 2>&1 | cut -c1-400 | tail -60
