# "Bad MAC": a fault that wasn't ours

2026-12-25 23:04 to 2026-12-26 04:52.

**Seen:** in the Linux guest on our VMM, `wget https://…` failed at every site with "TLS error from peer (alert code 20): bad MAC". The same
program on the same machine, outside the VM, worked. Plain downloads through the same guest were right byte for byte. It happened on AMD and Intel.

**First guess:** the guest's vector registers get lost when the VM stops. Then a macOS VM could have the same fault, in a network that had just been released.

**Cause:** BusyBox's `wget` starts `openssl` for HTTPS where there is one, and falls back to its own TLS where there is none. The machine had `openssl`, the small guest
didn't. So two different TLS programs were compared. BusyBox's own one fails the same way without any VM.

**Proof:** `openssl` hidden from the same BusyBox on a plain Linux machine: the same "bad MAC" from a local test server, with 1.36.1 and 1.37.0. With `openssl` in reach both work, and `strace` shows the switch.

**What came of it:** the guest check now has `openssl` and makes eight downloads of 40 MB at once inside the guest, compared by SHA-256. AES, SHA and the vector registers had no test of their own before.

**Lesson:** "the same program works outside" only counts when its surroundings are the same too. Emptying the search path took a minute and would have shown it at once.
