# VirtualMac1,1: the kernel we said didn't exist

2026-12-27. Reading only, on GitHub's Linux machines. Details: [research](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-2fb9xf/docs/research/virtualmac1-1.md).

- **The question:** Pedro found the name VirtualMac1,1 and asked whether it is a way to macOS 11 on Apple silicon, or an official one on Intel.
- **The answer to the question:** neither. It is VirtualMac2,1's first name, complete in one public file only, macOS 12.0 beta 1's update, where it still used the M1's chip id.
- **The find beside it:** macOS 11.3 and 11.3.1 have Apple's VM kernel on their system disk, with 182 of the 190 drivers of the first VM collection.
- **Our mistake before:** "macOS 11 has no VM kernel" came from looking at the images' boot files, 33 builds of them. The kernel lies on the disk inside the image, where nothing starts it. A search that finds nothing has to say where it looked.
- **How it was read:** a small reader fetches single files out of a 12 GB disk in Apple's image, by ranges, 60 to 190 MB per version.
- **Dead ends:** files packed with LZVN have no end mark on macOS, so the usual library refuses them. Our own unpacker then gave only zeros, because Python copied the buffer before the call filled it; a test against known data found that in a minute.
- **Not started yet:** nobody has shown this kernel running.
