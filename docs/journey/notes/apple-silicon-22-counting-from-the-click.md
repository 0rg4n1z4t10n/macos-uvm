# Counting from the click

26 December 2026, boot tests 0.0.27 and 0.0.28, macOS 27.3.1 in the VM.

We said that Terminal opens in about 3 seconds. The owner said that it takes far longer, above all after he opened our app anew, and asked for the
time in front of every line. He was right. Our count began when the VM started and ended with the window in the VM. It left out what we do on the
Mac before that, and the last step, the picture on his screen.

0.0.28 counts from his click, without a gap: each step ends where the next one begins. His three starts of Terminal:

| | Right after the update | Again | App opened anew |
|---|---|---|---|
| Making the disks | 24.9 s | 0 | 0 |
| The Mac's side and the VM up to our agent | 0.5 s | 0.26 s | 0.25 s |
| launchd and the window server | 1.1 s | 1.05 s | 1.05 s |
| Finding the Dock's place, telling the app to start | 0.28 s | 0.26 s | 0.26 s |
| Terminal, up to its first window | 2.1 s | 2.25 s | 2.1 s |
| The picture on the Mac | 0.02 s | 0.08 s | 0.16 s |
| **All** | **28.9 s** | **3.9 s** | **3.8 s** |

What the table told us:

- **Every update of ours made the base disk anew**, although nothing on it had changed. The disk's recipe held checksums of programs that aren't on it.
- **Our own helper lost time by waiting badly.** It needs macOS's window server, and until that was there it ended and was started again, every 0.1 s,
  each time with all of AppKit. Two more programs then asked the same question. One program that waits is enough.
- **launchd runs six small tasks one after the other before its first service.** Three of them take 0.5 s together. By hand, a second time, the same
  three take 0.06 s: most of the time goes into reading their files for the first time.
- **More than half of the start is Terminal itself**, and for over a second of it neither the app nor we write a line. What it does there is the next question.

What to keep from it: count from what the person does to what the person sees, and leave no step without a name.
