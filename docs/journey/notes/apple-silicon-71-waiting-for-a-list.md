# Waiting for a list

2026-12-28, Apple silicon, macOS 13 to 27 in full

macOS 12.6.1 in full answered our first command after 0.64 s. Every version from 13 on took 2.0 to 2.7 s, though the kernel wasn't slower.

A small probe that launchd starts at the very beginning answered after 0.58 s in 27.3.1. So the system was awake, and our agent alone was late. The probe is no way out: what it starts has no way to reach the system's services, and half of the usual tools fail there. But it could watch, and it showed about a hundred of Apple's services starting within a tenth of a second while our agent stood still.

Since macOS 13 what lies in /Library/LaunchDaemons goes through the list of background items, the one that System Settings shows. Apple's own folders don't. With the agent's file in /Library/Apple/System/Library/LaunchDaemons, Apple's place for its add-ons, the first answer came after 0.93, 0.96 and 1.73 s, against 1.95 to 2.64 s from the usual place, in turns. That run also had eight processors instead of four, and other work ran beside it, so the clean measurement is still to come. The list as the cause is our conclusion from the change of place, not something we saw it do.

What we took from it: "the system isn't up yet" and "our program isn't up yet" are two different sentences, and the second one is ours to fix.

**29 December:** the same move in 26.6.2, 15.6.1 and 14.6.1: 0.94, 0.88 and 0.80 s instead of 2.2 to 2.4. Every full macOS from 12 to 26 answers its first command in less than a second now, with four processors.
