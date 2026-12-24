# Trimming the kext list in guest memory

Read: XNU 11417.140.69, x86_64 RELEASE. Marks: **[S]** the source shows it (file:line), **[M]** measured here on made-up lists, **[I]** inferred, **[closed]** no source. No Apple file was used.
Short names: `OSKext` = `libkern/c++/OSKext.cpp`, `IOService`, `IOCatalogue` = `iokit/Kernel/*.cpp`, `xml` = `libkern/c++/OSUnserializeXML.y`, `bootstrap` = `libsa/bootstrap.cpp`.

## 1. Recommendation

Do it in three steps, each measured alone. Never drop kext entries unless step 2 turns out too slow.

1. **Strip the IDs nobody refers to.** Call `kc_trim_prelink_info(text, room, NULL, NULL)`. The kernel builds exactly the same objects, so nothing can break. It may be the largest single saving, because the kernel compares every numbered object with all earlier ones.
2. **Drop personalities whose `IOProviderClass` cannot exist in the VM**, plus keys the kernel never reads. Every kext entry stays, so no driver can wait for a missing bundle, and any kext can still be loaded by name or as a library.
3. Only if needed: drop whole entries. The function puts back whatever a kept entry needs, but user space can still ask for the rest (section 3).

| Made-up list, 239 kexts | Bytes | IDs | XNU's parser code with stand-in containers, on this host |
|---|---|---|---|
| as is, 5000 personalities, every object numbered | 4.50 MB | 45,060 | 0.6-0.9 s |
| step 1 | 4.09 MB | 7,320 | 0.07-0.10 s |
| step 2, keeping only `IOPCIDevice` and `IOResources` | 1.17 MB | 2,187 | 0.01-0.02 s |

Our own kernel in QEMU emulation, 3000 personalities, `mig_table` line to the platform expert line, 3 runs, with the kernel's real containers and catalogue [M]: 4.1-6.1 s as is, 2.4-3.8 s after step 1, 1.0-2.4 s after step 2 (USB classes only), 0.40-0.45 s for a list of 80 kexts. Emulated seconds: only the ratios mean anything. They resemble your 0.75-1.7 s against 0.09 s.

**First thing to check: does Apple's list number every object?** I can't tell without the file. The kernel's own writer does (`libkern/c++/OSSerialize.cpp:117-146`), but the collection comes from a closed tool. `python3 -I kclist.py KC` prints IDs and how many are used. If all are used, step 1 gives nothing and step 2 is the one that counts.

## 2. What happens in each case

| Case | Result |
|---|---|
| A personality names a bundle that is **not listed** | **The trap.** See below. |
| Kext listed, no or empty `IOKitPersonalities` | Harmless. Nothing goes to the catalogue (`OSKext:14951-14955`, `:14883-14886`). It still loads by name, as a library, or on a user-space request (`OSKext:10495-10516`). |
| Kext listed, a library in `OSBundleLibraries` missing | Load fails with "library kext not found" (`OSKext:9606-9614`, `:6644-6652`). That is an error, not "deferred", so matching goes on (`IOCatalogue:636-648`) and prints "Couldn't alloc class" (`IOService:4065-4071`). The driver is simply absent. |
| AppleImage4 or AMFI not registered | **Panic** "image4 / amfi interface not available" (`bsd/kern/kern_trustcache.c:128-134`, from `osfmk/kern/startup.c:827`). `loadSecurityExtensions` itself only loads what is there and ignores failures (`bootstrap:524-546`). |
| corecrypto missing | Panic at first AES-XTS use (`libkern/crypto/corecrypto_aesxts.c:51`). |
| `com.apple.driver.KextExcludeList` listed without `OSKextExcludeList` or with a bad version | **Panic** (`OSKext:4881-4887`, `:4908-4921`). |
| In the Mach-O as `LC_FILESET_ENTRY`, not in the list | Harmless. The kernel walks the entries for mach header slides (`osfmk/mach/dyld_kernel_fixups.h:420-439`) and for `__kalloc_type` (`osfmk/kern/kalloc.c:1002-1024`), and never compares them with the list. No OSKext is made. Its pages stay read-write-execute (`osfmk/x86_64/pmap.c:1347-1354`), because protection is set per listed kext (`OSKext:2295-2305`, `:7938-7943`). |
| `OSBundleRequired` missing | Read only for safe boot, `-x` (`OSKext:5133-5160`). |
| Entry without `CFBundleIdentifier`, a valid `CFBundleVersion`, or (with code) `_PrelinkExecutableSize` and `_PrelinkKmodInfo` | The entry is refused (`OSKext:3014-3076`, `:2089-2188`), which then equals "not listed": the trap. |

**The trap in detail [S].** `isModuleLoaded` asks for the bundle under `CFBundleIdentifierKernel`, else `CFBundleIdentifier` (`IOCatalogue:634-641`, `OSKext:3285-3289`). An unknown bundle becomes a request to user space and "deferred" (`OSKext:6096-6158`). The nub then:
- stops at that candidate, so all drivers with a lower score are not looked at, and those before it are not started either (`IOService:3897`, `:4000-4009`, `:4045`);
- keeps one busy count for itself and its parents (`:4267-4291`, `:5506-5560`) and never announces that it matched (`:5434-5446`).

It is tried again only when it is registered again, or when new drivers or a "module loaded" message arrive (`IOCatalogue:671-673`, `:1155-1194`), and stalls again. On `IOResources` this runs three waits in a row into their 30 s limits: `IORTC` and `IONVRAM` (`iokit/Kernel/IOStartIOKit.cpp:77-84`), then `IOBSD`, which prints `!BSD` (`iokit/bsddev/IOKitBSDInit.cpp:701-710`). So one such personality costs about 90 s [M: in our kernel silent gaps of 114 s and 57 s, that is 60 and 30 s with emulated time running 1.9 times slow; the same list with the bundle added has no gap]. No later `IOResources` driver starts, so an APFS root may never appear [I]. After process 1, quiet waits run into their limit, stretched fourfold on x86, and **panic** when an entitled program asked for that (`IOService:5682`, `:5795-5817`; on by default, `iokit/IOKit/IOKitDebug.h:163`). What kernelmanagerd does with a request it cannot fill is [closed].

The registry is never quiet before kernelmanagerd reports in anyway (`iokit/Kernel/IOStartIOKit.cpp:194`, `IOService:1229`).

## 3. The options compared

| | Saves | Can break | How you notice |
|---|---|---|---|
| **0. Unused IDs** | the square term of parsing | nothing | - |
| **a. Personalities only** | parsing, catalogue (square), matching | a device appears that has no driver | missing in `ioreg`; the kext is not in `kextstat` |
| **b. Whole entries** | as a, plus one OSKext object, a table entry and page protection per kext | later requests: LoadFromKC says not found (`OSKext:10501-10507`); System collection kexts that use it as a library fail; codeless kexts and dexts sent later (`OSKext:13379-13405`) that name it fall into the trap | "library kext ... not found"; busy nubs; `!BSD` |
| **c. Unread keys** | bytes only, few percent of a made-up list | closed code that reads them | unlikely [I] |

Option a can be undone while running: an entitled program can add personalities to the catalogue (`iokit/Kernel/IOUserClient.cpp:6108-6173`), and the kext is still there to load. After option b it is not.

**Keys.** The kernel reads: `CFBundleIdentifier`, `CFBundleVersion`, `CFBundleExecutable` (decides whether there is code, `OSKext:5009`), `CFBundlePackageType`, `CFBundleUEXTExecutable`, `AppleSecurityExtension`, `AppleKernelExternalComponent`, `ModuleIndex`, `_InfoPlistDigest` (only handed to user space, `OSKext:12384`), the `_Prelink*` keys, and many `OS*`/`IO*` keys, each also with `_x86_64` appended, which wins over the plain one (`OSKext:5826-5839`). `NSHumanReadableCopyright` and `CFBundleGetInfoString` are read only with the in-kernel linker (`OSKext:9792-9817`), which x86_64 does not configure (`config/MASTER.x86_64`). The function offers only keys that start with none of `OS`, `IO`, `_`, `Apple`, `kOS` and the `CFBundle` names above: `DT*`, `BuildMachineOSBuild`, copyright, `CFBundleName`, `LSMinimumSystemVersion` and so on. It never touches the inside of a personality, since drivers get it as their properties.

**What a rewriter must keep**
- The text is read up to its NUL; the section size is only compared with zero (`bootstrap:204-206`, `:248-249`). So leave the headers alone, write the shorter text at the same address, end it with a NUL.
- An IDREF must come after its object, or the *whole list* is refused (`xml:317-325`) and no kext exists. The same goes for a key used twice (`xml:349-358`), `<true />` with a space, and carriage returns.
- `_PrelinkKCID` (16 bytes, else panic, `OSKext:10878-10883`): the System collection and a chunklist check compare it (`OSKext:14195-14210`, `bsd/kern/chunklist.c:529-536`).
- No digest: I found nothing in the public source that hashes the list or the collection in memory. Whether a closed kext does is open. boot.efi's checks don't run here.
- macOS never frees this segment (`bootstrap:337-367`), so trimming saves time, not memory.

## 4. Rule for choosing

Keep a personality when its provider class, **or any subclass of it**, has an instance in the VM now or with a device you may add; lookup goes from the nub's class up to `IOService` (`IOCatalogue:233-245`).

1. Boot once with the full list and use everything later needed (network, disk images, a USB device if the VM is to have one). Record every class with instances, and all their parent classes (`ioclasscount`, `ioreg -l`).
2. Keep personalities on recorded classes, and on classes the kernel itself makes: `IOResources`, `IOUserResources`, `IOPlatformExpertDevice`, `IOService`, PCI and ACPI nubs.
3. Drop the others **by a list of classes to drop**, not to keep. A class nobody classified stays.
4. Always keep entries without personalities (libraries, codeless helpers), `OSKernelResource`, `AppleSecurityExtension`, `com.apple.kec.*`, `com.apple.kpi.*`, the names in `bootstrap:98-117` and the exclude list, and everything they depend on. The function enforces this for all but plain libraries, which it offers separately.
5. HFS, USB and network: decide by device. No USB controller means no USB nub, so those personalities can go. HFS hangs on `IOResources` or on media and is needed for disk images: keep it. Network stays.
6. Later gain: `IOPCIDevice` personalities whose IDs fit none of the VMM's devices. They cost most, as each PCI nub copies every one. The callback sees only the class, so this needs an extension.

## 5. What the cost depends on

| Work | Grows with | Where |
|---|---|---|
| Characters to objects | bytes | `xml:461`; 4.1 MB about 0.1 s here |
| Remembering IDs | **IDs squared**: the table is an unsorted array searched from the start | `xml:1186-1193`, `:1422`; `libkern/c++/OSDictionary.cpp:374-378` |
| Resolving IDREFs | IDREFs × IDs before them | `xml:1197-1206`; `OSDictionary.cpp:532-536` |
| A symbol per ID | IDs squared / 4096 buckets; growing needs another thread, and here the boot thread runs with interrupts off [I] | `OSSymbol.cpp:71`, `:265`; `startup.c:766-781` |
| Catalogue | personalities squared, twice: compared within a class, sorted into one set | `IOCatalogue:463-490`; `OSOrderedSet.cpp:268-279` |
| Matching | per nub: personalities of its class and parents | `IOCatalogue:231-245` |

## 6. The code

`kctrim.c`, `kctrim.h`: works in the caller's buffer, two temporary allocations. `may_go(ctx, what, bundle, name)` is asked for each entry, library, personality (name = provider class) and unread key. An object whose text goes while a later IDREF needs it moves to that place. On any doubt the text stays as it was: no NUL, malformed, forward reference, an ID or bundle twice. It checks its own output before copying it back. Time: 0.05 s for 4.5 MB; the result depends only on the collection and the choice, so it can be prepared once with the image.

In `kcboot.c`, right after `load_segment(fd, vmaddr, fileoff, filesize);` (compiles against the file of 11:40, not run in the VMM). `kc_drop_linkedit` later writes only where the collection has pointers to fix, which a text section should not have [I]:

```c
if (strncmp((const char *)lc + 8, "__PRELINK_INFO", 16) == 0 && *(const uint32_t *)(lc + 64) > 0) {
	uint64_t at = *(const uint64_t *)(lc + 72 + 32);
	if (at >= vmaddr && at < vmaddr + vmsize) {
		char *list = gpa(at - KERNEL_BASE);
		size_t room = vmaddr + vmsize - at, was = strnlen(list, room), now = kc_trim_prelink_info(list, room, NULL, NULL);
		fprintf(stderr, "kcboot: kext list %zu -> %zu bytes\n", was, now);
	}
}
```

Tests (`test.sh`): 43 cases, each also cut at every byte; mutated input under address and undefined-behaviour checks; and a comparison with XNU's own grammar code on small stand-in containers (`oracle/`): whatever was changed, it accepted before and after, with the same objects minus what was allowed to go (over a million mutated inputs; breaking the library, bundle or duplicate-key handling on purpose makes it fail). `boot/run.py` starts our kernel with a list.

## 7. Test on a Mac

1. `kclist.py KC`: bytes, IDs used and unused, classes, and bundles named but not listed. Write down the last line: a shipped list may already have some.
2. Step 1 alone. Break on entry and return of `__ZN12KLDBootstrap21readStartupExtensionsEv`; ten starts each way. `now` must be smaller than `was`; if equal, the function refused or there was nothing to strip.
3. Step 2 with the USB classes first. Same breakpoints, then compare with the full list: `kextstat` (same loaded kexts), `ioreg -l` (same tree, no nub still busy), serial log without `!BSD` or a silent gap of 30 s or more, "Couldn't alloc class" or "not found" lines that were not there before.
4. Add classes a group at a time. Keep a switch that turns the trim off.
