# A layer with macOS's full set of libraries (Intel)

The base comes from Apple's recovery system. Its library cache holds what recovery needs, and programs such as Safari or
those that use SwiftUI need libraries that are only in the full system's cache. A layer can bring that cache from the host's own
macOS, so that VMs that don't need it pay nothing.

**State (25 Dec 2026):** seen working on GitHub's Intel Macs with macOS 24H241 as host and as base (live 243 and 245 on branch
`claude/guest-init-zojnqy`). After the switch to launchd programs run on the layer's cache, and Foundation, WebKit, SwiftUI, SafariServices,
MapKit, PDFKit and Metal load. No app has been started with it yet. Another pair of host and base versions hasn't been tried.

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
- launchd is there later. A slow Mac, in turns: 27.8 and 13.3 s after the ask with the layer, 3.4 and 6.8 without it (live 245, two starts each, the
  first one with the disk not read before). On a quicker Mac 8.7 s (live 243). Why is being looked into; the first guess is Apple's signature of the cache,
  about 36 MB, which the kernel reads and copies before the first program can use it.
- Nothing before the switch: the first command runs on the base's cache.
