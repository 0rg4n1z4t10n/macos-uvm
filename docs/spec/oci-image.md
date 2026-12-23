# OCI image format for uvm VMs (v1)

Goals: any OCI 1.1 registry works, pulls and pushes transfer only what changed, zeros never travel, and the
manifest alone describes how to rebuild the disk.

## Manifest

```json
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "artifactType": "application/vnd.uvm.vm.v1",
  "config": {
    "mediaType": "application/vnd.uvm.config.v1+json",
    "digest": "sha256:…",
    "size": 4210
  },
  "layers": [
    { "mediaType": "application/vnd.uvm.auxstorage.v1", "digest": "sha256:…", "size": 33554432 },
    { "mediaType": "application/vnd.uvm.disk.chunk.v1+lz4", "digest": "sha256:…", "size": 101236541,
      "annotations": { "io.github.0rg4n1z4t10n.uvm.chunk.offset": "0",
                       "io.github.0rg4n1z4t10n.uvm.chunk.uncompressed-digest": "sha256:…",
                       "io.github.0rg4n1z4t10n.uvm.chunk.uncompressed-size": "268435456" } }
  ],
  "annotations": {
    "org.opencontainers.image.source": "https://github.com/0rg4n1z4t10n/macos-uvm",
    "org.opencontainers.image.created": "2026-12-23T00:00:00Z",
    "io.github.0rg4n1z4t10n.uvm.os.version": "27.2",
    "io.github.0rg4n1z4t10n.uvm.os.build": "27C52"
  }
}
```

Registries that predate `artifactType` still accept the manifest; clients fall back to the config media type.

## Config blob (`application/vnd.uvm.config.v1+json`)

```json
{
  "version": 1,
  "platform": { "os": "darwin", "architecture": "arm64" },
  "os": { "version": "27.2", "build": "27C52" },
  "hardwareModel": "<base64 VZMacHardwareModel.dataRepresentation>",
  "machineIdentifier": "<base64 VZMacMachineIdentifier.dataRepresentation>",
  "defaults": { "cpus": 4, "memory": 8589934592, "display": { "width": 1920, "height": 1080, "ppi": 144 },
                "user": "admin", "workdir": "/Users/admin", "cmd": ["/bin/zsh", "-l"] },
  "disk": {
    "format": "raw",
    "size": 107374182400,
    "chunkSize": 268435456,
    "chunks": [ { "index": 0, "digest": "sha256:<uncompressed>" }, { "index": 1, "hole": true } ]
  },
  "overlays": [],
  "provenance": { "uvm": "0.0.1", "manifestDigest": "sha256:…", "lockDigest": "sha256:…" }
}
```

- `disk.chunks` lists every index from 0 to `ceil(size / chunkSize) - 1`. A `hole` chunk is all zeros and has no layer.
- The last chunk may be shorter than `chunkSize`.
- `disk.format` is `raw` in v1. `asif` is reserved for when bases are stored as ASIF.

## Layers

| Media type | Content |
|---|---|
| `application/vnd.uvm.auxstorage.v1` | `VZMacAuxiliaryStorage` file, uncompressed (small) |
| `application/vnd.uvm.disk.chunk.v1+lz4` | One disk chunk, LZ4 frame (Apple `COMPRESSION_LZ4`) |
| `application/vnd.uvm.disk.asif-overlay.v1+lz4` | One chunk of an ASIF overlay file (stacked images, after v1) |

Rules:

- Layer order: aux storage, base disk chunks by index, then overlay chunks grouped by overlay in stack order.
- Each chunk layer carries its offset and its uncompressed digest and size as annotations (the VM tool is the source of truth for the exact keys), so a puller can check its local cache before
  downloading, and a pusher can skip uploads with a `HEAD` on the blob.
- Chunks are compressed independently, so pulls run in parallel and resume per chunk.

## Stacked images (macOS 27 hosts, after v1)

`overlays` in the config lists ASIF overlays in stack order, each `{ "digest": "sha256:<file digest>", "size": …,
"chunks": <count> }`. A base image and its child share every base chunk blob, so a child push uploads only its
overlays. Hosts on macOS 26 cannot use DiskImageKit, so `uvm pull` on 26 refuses stacked images with a clear message,
and `uvm build` publishes flat images unless `--stacked` is given.

## Pull algorithm

1. Fetch manifest and config. Verify `platform`, OS minimums, and (with `--verify`) the cosign signature.
2. Create `bases/<manifest-digest>.partial/disk.img` as a sparse file of `disk.size` (`ftruncate`).
3. For each non-hole chunk, in parallel (default 4): if a local base already has a chunk with the same uncompressed
   digest, copy that range (or clone it), else download, verify the compressed digest, decompress, verify the
   uncompressed digest, and `pwrite` at `index * chunkSize`, skipping all-zero 64 KiB runs so the file stays sparse.
4. Write aux storage and config, then rename `.partial` to the final directory and mark it read-only.

## Tart import

`application/vnd.cirruslabs.tart.config.v1`, `…tart.disk.v2` (lz4 chunks with `org.cirruslabs.tart.uncompressed-size`
and `…uncompressed-content-digest` annotations) and `…tart.nvram.v1` are read on pull and converted into a local uvm
base. The disk chunks are concatenated in order; Tart chunk boundaries do not need to align with ours. Tart stacked
ASIF overlays are supported on macOS 27 hosts. uvm never pushes Tart's format.
