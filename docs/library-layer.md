# A layer with macOS's full set of libraries (Intel)

The base comes from Apple's recovery system. Its library cache holds what recovery needs, and programs such as Safari or
those that use SwiftUI need libraries that are only in the full system's cache. A layer can bring that cache from the host's own
macOS, so that VMs that don't need it pay nothing.

**State (25 Dec 2026):** seen working on GitHub's Intel Macs with macOS 24H241 as host and as base (live 243 and 245 on branch
`claude/guest-init-zojnqy`). After the switch to launchd programs run on the layer's cache, and Foundation, WebKit, SwiftUI, SafariServices,
MapKit, PDFKit and Metal load. No app has been started with it yet. Another pair of host and base versions hasn't been tried.

## Another source

`docs/full-macos.md` on `claude/project-thread-yqp5jv`, "Only the library cache", describes a tool that takes the full cache out of Apple's update on Linux, for
Intel and Apple silicon, 11.0.1 to 27.3.1. With it the host's own files aren't needed, and the layer can have the base's build whatever the host runs. Not tried
with this layer yet. The files stay Apple's: the rules below hold for them too.

## Making it

The files are Apple's: make the layer on the machine that uses it, from that machine's macOS, and never push it to a registry, a
release, an artifact or a cache.

1. **Source:** `/System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld/` on the host, every `dyld_shared_cache_x86_64h*` except `.map`, `.symbols`
   and `.atlas`. On 24H241 that is seven files, 4.6 GB. The guest's processor is an `x86_64h` one, so the plain `x86_64` files aren't used.
2. **Same build:** use a host whose build number (`sw_vers -buildVersion`) is the base's. The base's programs and dyld go with their own build's
   libraries; what happens with another build isn't known.
3. **Volume:** an HFS+ disk image (`hdiutil create -size 5200m -fs HFS+ -layout GPTSPUD -type UDIF`), attached with `-owners on`. Copy each file straight into
   it. A second copy on the way (`-srcfolder`) costs another 4.6 GB of disk and minutes.
4. **Owner:** all of it root's, `chown -R 0:0`. The kernel refuses a library cache that isn't, and programs then keep the base's without a word.
5. **Description**, `uvm-layer.json` at the volume's top:
   ```json
   {"order": 10, "mount": "/System/Library/dyld", "libraries": true}
   ```
6. **Start** the VM with the image as a further read-only disk (`DISKS=libs.dmg:ro`) and `uvm.layers=N` in the boot arguments, N being the number of
   layers, so that commands and launchd wait for them.
7. **Take it into use:** `kill -USR1 1` in the VM, or `uvm.launchd=1` at the start. Process 1 sets `vm.shared_region_pivot`, which only it may, and
   becomes Apple's launchd; every program started from then on has the new cache. What ran before keeps the base's.

To check: `_dyld_get_shared_cache_uuid()` in a small program gives another UUID than before the switch.

## What it costs

- 4.6 GB on the host's disk, and the time to copy it: 1 to 6 minutes on GitHub's Macs.
- launchd is there later, by about 5 s here with Apple's signature of the cache. A Mac of middling speed, in turns, seconds from the ask to launchd's
  first answer, asked from the host (live 245):

  | Libraries | launchd answers after |
  | --- | --- |
  | the base's own | 7.7, 5.6, 6.4 |
  | the layer, with Apple's signature, some 36 MB of hashes | 10.2, 11.9 |
  | the layer, signed again for the code only, 16 MB (`sudo env CACHE_HASHES=code vmm/recovery/resign.py FILES`) | 5.9, 9.5 |
  | the layer, hardly any signature and the kernel's check of it off, only to see what it costs | 4.9, 3.2 |

  So the signature, which the kernel reads and copies before the first program can use the cache, is most of the difference, as far as so few starts tell.
  Signing again takes the hashes of the data pages away, not those of the code, and Apple's own signature with them. A slower Mac took 27.8 and 13.3 s with the
  layer and 3.4 and 6.8 without. Why even the base takes 3 to 8 s there, while the runner's services were there after 1.5 to 1.8 s, is being looked into.
- Nothing before the switch: the first command runs on the base's cache.
