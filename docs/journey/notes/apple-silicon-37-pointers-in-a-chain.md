# Pointers in a chain

27 December 2026, on Pedro's M5 Max.

The kept sandbox rules ran in macOS 27.0 and crashed the first service in 26 and older. We had a whole evening of guesses about it: the signed pointers, the re-export, the entitlements, the platform.

**The answer was in Apple's own published source of dyld.** While a build waited for one of GitHub's Macs, we read how dyld finds the pointers that it has to fill in. For files marked arm64e there are two forms. Today's is a table of its own. The first one, from the first iPhones with signed pointers, hides in the
old list of bindings: the list only names the functions, and the pointers themselves form a chain, each saying which name belongs in it and how far the next one is. The linker that we use on Linux knows neither. It writes the plain old list. macOS 27 forgives that. Older versions read it as the first form, find no
chain, and fill in nothing. The first call into another library jumps to nowhere.

So a hundred lines of Python now rewrite the list into the chain. It worked at the first try on 26.6.2, then on 15.6.1, 14.6.1, 13.6 and 12.6.1.

**What it brings,** click to first picture, middle of seven on 27.3.1: Web Browser 813 to 696 ms, Startup Disk 768 to 670, Disk Utility 825 to 752, Terminal 1110 to 1058. The older versions gain too, up to 0.16 s.

**Is it safe?** We threw the kept rules away and had other VMs make them again. All 24 came out the same, byte for byte.

**And the guess about last night was right.** The log says that the session's programs "used more memory than is allowed together". Those were VMs that went on after we had ended their starter by force. With 0.0.41 a VM is gone within a second, and after 80 starts the Mac has as much free memory as before.
