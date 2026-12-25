# 8. Every macOS from 10.8 to 26

23 December 18:00 to 25 December 15:30 UTC.

The owner's wish, 24 December 16:05: "ensuring all public production builds of macOS run and boot as expected", with 10.9 "if possible". For now the oldest and the newest build of each major version that Apple still offers stand for the rest. PowerPC is left out.

## First round: through firmware

In the first night, every version from 10.7 to 26 reached recovery's menu, in our VMM and in QEMU, after 112 to 450 s. What each needed:

| Version | What we saw | Cause |
|---|---|---|
| 26 | `boot.efi` stopped | It wants 194 MB where the firmware sat; a choice of another address cured it |
| 10.13 to 10.15 and older | No network | Our copy of an Intel network card had to answer for a chip and a link interrupt that macOS waits for |
| 10.10 and older | The boot loader found nothing | Their images use a partition table of 2,048-byte blocks |
| 10.7 | "Read error 0x3" | OpenCore's file system driver can't read files in more than eight pieces; copied anew, it worked |
| 10.7 | Services hung | A machine ID of all zeros in the configuration we used. The same kind of fault stopped the direct boot that night ([chapter 2](02-direct-boot.md)) |
| 10.4 to 10.6 | The kernels start, then no root disk or no fitting drivers | Apple offers only updates of them, no whole systems |

## Second round: the direct boot

Up to 10.15 the kernel and its drivers are one packed program. The loader learned to unpack it. All real kernels were then checked on Linux, which can read them without running macOS, before the first Mac was asked for.

**Every build tried starts, takes commands and reaches the web, 3 of 3 starts each** (25 December, medians, GitHub's Intel Macs):

| macOS | First command | Web answer |
|---|---|---|
| 26.7.5, 26.0 | 3.29, 3.53 s | 5.34, 5.34 s |
| 15.8.5, 15.0 | 2.94, 6.76 s | 4.53, 9.34 s |
| 14.8.10, 14.0 | 4.56, 3.75 s | 6.79, 6.02 s |
| 13.7.8, 13.0 | 3.62, 3.25 s | 5.76, 5.30 s |
| 12.7.6, 12.0.1 | 4.71, 3.44 s | 6.84, 5.00 s |
| 11.7.11, 11.0.1 | 4.02, 3.39 s | 6.69, 5.45 s |
| 10.15.7, 10.14.6, 10.13.6 | 10.04, 9.94, 7.91 s | 14.84, 16.24, 12.98 s |
| 10.12.6, 10.11.6, 10.10.5 | 8.41, 7.68, 11.70 s | 12.29, 11.26, 16.58 s |
| 10.9.5 | 5.22 s | 9.28 s |
| 10.8.5 | 8.50 s | 15.02 s |

The Macs differ too much for comparing versions by a few seconds. 10.8.5 was called "not reliable" at first, with 3 of 6 starts that stopped; after the last fix it did 21 of 21. The versions up to 10.15 take longer because they have no fast drivers for our disks.

## The hunts worth telling

- **Names didn't resolve up to macOS 14.** Ping and TCP worked. A log of each packet showed that the answers reached the VM. The system then counted all of them as "dropped due to full socket buffers". The application firewall's driver holds back every UDP packet until a service has judged the program, and our start has no such service. The driver isn't loaded now; `--secure` loads it again.
- **2 MB of an 8 MB file came out of macOS 11.** The guest believed that all had gone. Its kernel cuts a write into packets of 64 KB and fills in the length only for the first one. Our agent never writes more than that at once.
- **Shutting down took 14 s, and 30 on 10.9.** The kernel waits for programs that catch the "please end" signal, and ours did. 1.3 s instead of 14 on macOS 14.
- **10.8's network helper ended at once.** The compiler had swapped a function for a safer one that came with 10.9.
- **An empty set that can't grow:** 10.8 and 10.9 refuse to name all network cards at once, because Apple's own code compares with a capacity of 0. Asking for one card works.

## Where the old versions come from

Apple's installers for the first builds of 11 to 26 are gone. The Internet Archive lists them all but handed out only one, 13.0, in 25 tries each. Then we found that **Apple still serves the whole updates of these builds**, 11 to 17 GB each, which hold the recovery system; only that part is read, in under a minute, and checked against Apple's signature. In all, 186 versions can be named in a manifest as `from: recovery:VERSION`. That is written and has run on Macs, and isn't released yet.

The same updates hold all of macOS. A base with a whole macOS of another version than the Mac's would cost 7 to 10 GB of download; that is a proposal (`docs/full-macos.md`).

Sources: `docs/guest-versions.md`, `recovery-versions.md` and `full-macos.md` on `claude/project-thread-yqp5jv`.
