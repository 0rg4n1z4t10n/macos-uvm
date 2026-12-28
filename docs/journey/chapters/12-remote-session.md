# 12. A shell in the VM on the owner's Mac

25 December 19:26 to 21:33 UTC.

## Why

GitHub's Apple silicon Macs can't run our VMs. So each question about windows took a build, a hand-over, a run by the owner and a report. The owner proposed a tunnel with SSH into the VM on their own Mac.

## How it was made safe enough

- **Only the VM.** A small SSH server of our own runs inside the VM. The Mac's files and shell aren't reachable, the VM has no network in this mode, and forwarding is off.
- **One key**, made for this, no password.
- **Off until pressed.** A button in the test app opens it; Stop closes it, and so do the VM's end and a limit of two hours.
- **The owner's own tunnel**, on their account. Its name isn't in this repository.

**A no on the way:** the session that was to build it was stopped by a safety check at first, since a colleague's word isn't the owner's. The owner had only asked whether it would help. Their "Yes, build it" came at 19:26, and it was built with the limits above. Setting up the tunnel had its own detours, among them certificates that cover only one level of names on a free plan.

## What it brought

It worked at the first try, 21:14. In 20 minutes it answered questions that builds and reports hadn't settled all day:

- the cause and the cure of the 30 s of black ([chapter 11](11-apple-silicon.md#thirty-seconds-of-black));
- which two services Disk Utility needs to list disks;
- why a click on the Dock icon failed;
- that Startup Disk and the repair assistant draw right.

**Limits:** what must be there before the first process can't be tried in a running VM. Programs end with the connection that started them. The VM's own picture can't be used to time the black, since it can be taken before the window server shows anything. The time came from the graphics driver's record of the last picture handed over.

The list of questions and answers is in [notes/apple-silicon-08-remote-session.md](../notes/apple-silicon-08-remote-session.md).

## The night after

On 26 December from 03:03 a session could stay open for the night, twelve hours in place of two. The VM comes back by itself when it ends, and the Mac's screen may be off. Most finds of [chapter 14](14-safari.md) were made this way, without a test by the owner in between.
