# Windows open, but every pixel is black

2026-12-25, boot tests 0.0.8 to 0.0.10.

- **Seen:** Terminal's window opened with bash in it and a typed command ran, but no pixel was lit, neither in our picture nor in the guest's own.
- **Tried first:** taking the picture later, starting apps only once the window server takes connections. No change.
- **Cause:** Apple's graphics framework on the host prints it only with `OS_ACTIVITY_DT_MODE=enable`: "Got exception on channel 3 cmd 56 (Task size too
  large)", then "Invalid task" for all that follows.
- **Cure:** the card's `deviceFeatureLevel`. In our process, levels 1 and 2 drew, 0, 3 and 4 didn't. Later: the newest level also draws when
  the card runs in a process of its own (see 05).
- **Proof:** a test program in the guest fills a window red and reads it back: 60,000 of 60,000 points were red. This ran on a GitHub Mac under emulation,
  since Apple's graphics framework works there even though its hypervisor doesn't.
- **Then:** level 2 ended the host's process in 0.0.10, level 1 didn't in 0.0.11. On that build Terminal was seen for the first time.
