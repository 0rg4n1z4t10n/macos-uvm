# The ticket came

2026-12-28, Apple silicon, macOS 26.6.2

Six requests to Apple's signing service all came back with "STATUS=8, An internal error occurred". That line says nothing about what is wrong, so we stopped asking and fixed the request on paper: which fields two open source clients send, and which rules Apple's own manifest gives for each part. Five things were wrong, among them a missing number for the request itself, parts sent that have no rules, and a second kind of ticket that doesn't share the first one's fields. The next request was signed, and so was every one after it, even for 14.6.1, which is long out of date for real Macs.

A signed ticket alone didn't start 26.6.2. Each start named one more thing it missed: the second kind of ticket in place of the first, the images under the names `os.dmg` and `app.dmg` with their hash and list of programs beside them, a second copy under the name `os.clone.dmg`, and an empty folder `Incoming/OS`. We found the names by reading what words the startup program holds, not by guessing.

Then the kernel said "successfully validated the payload and the manifest", and 26.6.2 came up to its login window. In 27 none of this is needed, because the libraries lie there as plain files.

What we took from it: Apple's check needn't be switched off where one can simply pass it.
