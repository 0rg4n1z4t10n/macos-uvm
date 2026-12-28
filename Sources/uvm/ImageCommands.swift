import ArgumentParser
import Foundation
import UVMCore
#if os(macOS) && arch(arm64)
import UVMVirtualization
#endif

enum ImageOps {
    /// Pulls `ref` unless the local copy already has the remote manifest digest.
    static func pull(store: Store, ref: ImageReference, quiet: Bool) async throws -> LocalImage {
        var remote = try ref.requireRemote()
        let client = try RegistryClient(reference: remote)
        let found: (OCIManifest, String)
        let arm64 = ImageNames.arm64(remote)
        if VMM.guestArch == Arch.arm64, arm64 != remote, let fetched = try? await client.fetchManifest(reference: arm64.reference) {
            if !quiet { Console.info("taking \(arm64), its image for Apple silicon") }
            remote = arm64
            found = (fetched.0, fetched.1)
        } else {
            let fetched = try await client.fetchManifest(reference: remote.reference)
            found = (fetched.0, fetched.1)
        }
        let (manifest, digest) = found
        let image: LocalImage
        if store.hasImage(remote), let local = try? store.image(remote), local.meta.manifestDigest == digest {
            if !quiet { Console.info("\(remote) is up to date (\(digest.prefix(19)))") }
            image = local
        } else {
            let staging = try store.paths.makeTemporaryDirectory(prefix: "pull")
            #if canImport(Darwin)
            let waitForWorkDisk = DirectBootSession.workDiskTemplateInBackground()
            defer { waitForWorkDisk() }
            #endif
            do {
                let transfer = ImageTransfer()
                _ = try await transfer.pull(manifest: manifest, digest: digest, client: client, into: staging,
                                            progress: quiet ? nil : Console.progress("pull"))
                try await RecoveryBase.materialize(store: store, bundle: VMBundle(url: staging), quiet: quiet)
                image = try store.commitImage(from: staging, as: remote,
                                              meta: ImageMeta(reference: remote.description, manifestDigest: digest, source: remote.description))
            } catch {
                try? FileManager.default.removeItem(at: staging)
                throw error
            }
            if !quiet { Console.info("pulled \(remote) (\(digest.prefix(19)))") }
        }
        return image
    }
}

struct Pull: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Download an image from a registry (no-op when up to date).")

    @Flag(name: [.customShort("q"), .long], help: "Only print errors.") var quiet = false
    @Argument(help: "Image reference, for example ghcr.io/org/image:tag.") var image: String

    func run() async throws {
        let store = try openStore()
        _ = try await ImageOps.pull(store: store, ref: try ImageReference(parsing: image), quiet: quiet)
    }
}

struct Push: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Upload an image to a registry.")

    @Option(name: .long, help: "Additional tags to point at the same manifest.") var tag: [String] = []
    @Option(name: .long, help: "Parallel uploads.") var concurrency: Int = 4
    @Flag(name: .long, help: "Run the checks and list what would be uploaded, without uploading.") var dryRun = false
    @Argument(help: "Local image.") var image: String
    @Argument(help: "Remote reference (default: the local name).") var target: String?

    func run() async throws {
        let store = try openStore()
        let ref = try ImageReference(parsing: image)
        let local = try store.image(ref)
        var remote = try ImageReference(parsing: target ?? image)
        if !dryRun { _ = try remote.requireRemote() }
        let config = try local.bundle.config()
        if config.base?.layout == BaseImage.arm64Direct, remote.registry != nil {
            let named = ImageNames.arm64(remote)
            if named != remote { Console.info("an image for Apple silicon goes to \(named), beside the Intel one") }
            remote = named
        }
        try PushPolicy.check(config: config)
        if let base = config.base {
            let sources = local.bundle.bootDirectory.appendingPathComponent("sources.sha256")
            var baseFiles = FileManager.default.fileExists(atPath: sources.path) ? try PushPolicy.baseFiles(sources) : [:]
            var basePaths: Set<String> = []
            let layers = try config.disks.map { ($0, try DiskContents.list(local.bundle.diskURL(named: $0.name))) }
            if base.kind != BaseImage.hostFiles, baseFiles.isEmpty {
                throw UVMError(base.layout == BaseImage.arm64Direct
                               ? "push of images on the Apple silicon base isn't there yet: uvm has no list of the base's files to check that \(ref)'s layers hold none of Apple's, so nothing was pushed"
                               : "\(ref)'s base has no list of its files (\(sources.path)), so uvm can't check that its layers hold none of Apple's, and nothing was pushed; build the image again with this uvm",
                               tag: "base-unlisted")
            }
            if base.kind == BaseImage.hostFiles {
                (baseFiles, basePaths) = try HostBase.files(of: local.bundle.diskURL, layerSizes: Set(layers.flatMap { $0.1.map(\.size) }))
                Console.info("base: \(base.reference) (each Mac with build \(base.osBuild ?? "?") makes it from its own macOS; not pushed)")
            } else {
                Console.info("base: \(base.reference) (each Mac makes it from Apple's file; not pushed)")
            }
            if let services = config.services, !services.isEmpty {
                Console.info("services: \(services.joined(separator: ", ")) (each Mac makes their layer from its own base; not pushed)")
            }
            Console.info("layer files (no file of the base's, nothing under System/Library or dyld):")
            for (disk, entries) in layers {
                try PushPolicy.checkLayer(name: disk.name, files: entries.map { ($0.path, $0.sha256) }, baseFiles: baseFiles, basePaths: basePaths)
                Console.info("disk \(disk.name): \(entries.count) files")
                for e in entries { Console.info("  \(e.path) (\(e.size) bytes, sha256 \(e.sha256.prefix(12)))") }
            }
        }
        if dryRun {
            Console.info("dry run: nothing uploaded")
            return
        }
        let start = Date()
        let digest = try await ImageTransfer(concurrency: max(1, concurrency))
            .push(bundle: local.bundle, to: remote, extraTags: tag, progress: Console.progress("push"))
        if remote == ref {
            var meta = local.meta
            meta.manifestDigest = digest
            try JSON.write(meta, to: local.bundle.url.appendingPathComponent(BundleFile.imageMeta))
        }
        Console.info("pushed \(remote) in \(String(format: "%.0f", Date().timeIntervalSince(start))) s")
        Console.output(digest)
    }
}

struct ImageRow: Codable {
    var reference: String
    var digest: String?
    var created: String
    var os_version: String?
    var cpus: Int
    var memory_bytes: UInt64
    var disk_bytes: UInt64
    var on_disk_bytes: UInt64
}

struct Images: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List local images.")

    @Option(name: .long, help: "table or json.") var format: OutputFormat = .table
    @Flag(name: [.customShort("q"), .long], help: "Only print references.") var quiet = false

    func run() async throws {
        let store = try openStore()
        if quiet {
            for img in store.images() { Console.output(img.reference.description) }
            return
        }
        let rows = store.images().map { img in
            ImageRow(reference: img.reference.description, digest: img.meta.manifestDigest, created: iso(img.meta.created),
                     os_version: img.config.osVersion, cpus: img.config.cpuCount, memory_bytes: img.config.memorySize,
                     disk_bytes: img.config.diskSize, on_disk_bytes: img.bundle.allocatedSize())
        }
        switch format {
        case .json:
            Console.output(String(decoding: try JSON.encoder().encode(rows), as: UTF8.self))
        case .table:
            Table.print(["IMAGE", "MACOS", "DISK", "ON DISK", "CREATED"], rows.map {
                [$0.reference, $0.os_version ?? "-", ByteSize.format($0.disk_bytes), ByteSize.format($0.on_disk_bytes), $0.created]
            })
        }
    }
}

struct Tag: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Give an image another name (an instant clone).")
    @Argument var source: String
    @Argument var target: String

    func run() async throws {
        try openStore().tag(try ImageReference(parsing: source), as: try ImageReference(parsing: target))
    }
}

struct RemoveImage: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "rmi", abstract: "Delete local images.")
    @Flag(name: [.customShort("f"), .long], help: "Ignore images that are missing.") var force = false
    @Argument var images: [String]

    func run() async throws {
        let store = try openStore()
        for image in images {
            do {
                try store.removeImage(try ImageReference(parsing: image))
            } catch let e as UVMError where e.code == .notFound && force {
                continue
            }
        }
    }
}

struct Inspect: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Print an image's or instance's configuration as JSON.")
    @Argument var name: String

    func run() async throws {
        let store = try openStore()
        struct Output: Encodable { var kind: String; var meta: AnyEncodable; var config: VMConfig; var path: String }
        if let ref = try? ImageReference(parsing: name), store.hasImage(ref) {
            let img = try store.image(ref)
            let out = Output(kind: "image", meta: AnyEncodable(img.meta), config: img.config, path: img.bundle.url.path)
            Console.output(String(decoding: try JSON.encoder().encode(out), as: UTF8.self))
            return
        }
        let inst = try store.instance(name)
        let out = Output(kind: "instance", meta: AnyEncodable(inst.meta), config: try inst.bundle.config(), path: inst.bundle.url.path)
        Console.output(String(decoding: try JSON.encoder().encode(out), as: UTF8.self))
    }
}

struct AnyEncodable: Encodable {
    let value: Encodable
    init(_ value: Encodable) { self.value = value }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}

struct Build: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Build an image from a manifest (uvm.yaml or Uvmfile).",
        discussion: "Each step's disk is cached: a rebuild boots the last unchanged step's disk and only runs what changed.")

    @Option(name: [.customShort("f"), .long], help: "Manifest file (default: uvm.yaml or Uvmfile in the context directory).") var file: String?
    @Option(name: [.customShort("t"), .long], help: "Name of the resulting image.") var tag: String
    @Flag(name: .long, help: "Ignore the step cache.") var noCache = false
    @Flag(name: .long, help: "Push the image after building.") var push = false
    @Option(name: .long, help: "Build one of the installed example manifests (minimal, runner) instead of a directory.") var example: String?
    @Argument(help: "Context directory (default: current directory).") var context: String = "."

    func run() async throws {
        #if !os(macOS)
        throw UVMError("building images needs macOS")
        #endif
        let store = try openStore()
        var dir = URL(fileURLWithPath: (context as NSString).expandingTildeInPath).standardizedFileURL
        if let example {
            dir = try SharedFiles.root().appendingPathComponent("examples").appendingPathComponent(example)
            guard FileManager.default.fileExists(atPath: dir.path) else {
                throw UVMError.notFound("example \(example) (available: \(SharedFiles.examples().joined(separator: ", ")))")
            }
        }
        let manifestURL: URL
        if let file {
            manifestURL = URL(fileURLWithPath: (file as NSString).expandingTildeInPath, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
        } else if let found = BuildManifest.find(in: dir) {
            manifestURL = found
        } else {
            throw UVMError.notFound("uvm.yaml or Uvmfile in \(dir.path)")
        }
        var manifest = try BuildManifest.load(from: manifestURL)
        if file != nil, context != "." { manifest.baseDirectory = dir }
        let target = try ImageReference(parsing: tag)
        if !manifest.run.isEmpty {
            Console.info("ports and volumes of \(manifestURL.lastPathComponent) are for \(target) on this Mac only; they are never pushed")
        }
        var ownBase = false
        switch manifest.source {
        case .recovery, .host: ownBase = true
        default: break
        }
        if ownBase {
            let builder = await RecoveryBuilder(store: store, manifest: manifest, log: { Console.info($0) })
            await MainActor.run { builder.useCache = !noCache }
            let image = try await builder.build(tag: target)
            Console.output(image.reference.description)
            if push {
                var p = try Push.parse([target.description])
                try await p.run()
            }
            return
        }
        #if os(macOS) && arch(arm64)
        let builder = await ImageBuilder(store: store, manifest: manifest, log: { Console.info($0) }) { ref in
            try await ImageOps.pull(store: store, ref: ref, quiet: false)
        }
        await MainActor.run { builder.useCache = !noCache }
        let image = try await builder.build(tag: target)
        Console.output(image.reference.description)
        if push {
            var p = try Push.parse([target.description])
            try await p.run()
        }
        #else
        throw UVMError.usage("this manifest builds on Apple silicon Macs; on Intel Macs use `from: recovery` or `from: host`")
        #endif
    }
}

struct Login: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Save registry credentials in the macOS Keychain.")

    @Option(name: [.customShort("u"), .long]) var username: String
    @Flag(name: .long, help: "Read the password or token from stdin.") var passwordStdin = false
    @Argument(help: "Registry host, for example ghcr.io.") var registry: String

    func run() async throws {
        var password: String
        if passwordStdin {
            password = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        } else {
            guard let p = getpass("Password or token: ") else { throw UVMError.usage("no password given") }
            password = String(cString: p)
        }
        password = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !password.isEmpty else { throw UVMError.usage("empty password") }
        try CredentialStore.save(host: registry, credentials: RegistryCredentials(username: username, password: password))
        Console.info("saved credentials for \(registry)")
    }
}

struct Logout: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Remove saved registry credentials.")
    @Argument var registry: String

    func run() async throws { try CredentialStore.remove(host: registry) }
}

struct Prune: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Free disk space: stopped ephemeral instances, temporary files and, optionally, the build cache.")

    @Flag(name: .long, help: "Also delete the build step cache.") var buildCache = false
    @Flag(name: .long, help: "Also delete downloaded IPSW files.") var ipsw = false

    func run() async throws {
        let store = try openStore()
        for inst in store.instances() where inst.state == .stopped && inst.meta.ephemeral {
            DirectBootSession.discardRunDirectory(for: inst.bundle.url)
            try? store.deleteInstanceFiles(inst.name)
        }
        store.pruneTemporary()
        if buildCache { try? FileManager.default.removeItem(at: store.paths.cache.appendingPathComponent("build")) }
        if ipsw { try? FileManager.default.removeItem(at: store.paths.ipswCache) }
    }
}

struct Import: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Import a VM bundle directory as an image.",
        discussion: """
        Apple silicon bundles hold config.json (with hardwareModel), disk.img and nvram.bin.
        Intel bundles ("arch": "amd64" in config.json) need only config.json and a raw disk.img;
        a firmware/ folder overrides the backend's installed firmware. Use it for base images
        made outside uvm, such as a custom minimal macOS disk.
        """)

    @Argument(help: "Bundle directory.") var directory: String
    @Argument(help: "Image name.") var image: String

    func run() async throws {
        let store = try openStore()
        let dir = URL(fileURLWithPath: (directory as NSString).expandingTildeInPath)
        let bundle = VMBundle(url: dir)
        guard bundle.hasDisk else { throw UVMError.notFound("disk.img in \(dir.path)") }
        let config = try bundle.config()
        if Arch.normalize(config.arch) == Arch.arm64, config.base?.layout != BaseImage.arm64Direct {
            guard FileManager.default.fileExists(atPath: bundle.nvramURL.path) else { throw UVMError.notFound("nvram.bin in \(dir.path)") }
            guard config.hardwareModel != nil else { throw UVMError("config.json has no hardwareModel") }
        }

        let ref = try ImageReference(parsing: image)
        let saved = try store.saveImage(from: bundle, as: ref, meta: ImageMeta(reference: ref.description, source: "import:\(dir.path)"))
        if config.diskSize == 0, let size = (try? FileManager.default.attributesOfItem(atPath: saved.bundle.diskURL.path))?[.size] as? NSNumber {
            var stored = try saved.bundle.config()
            stored.diskSize = size.uint64Value
            try saved.bundle.writeConfig(stored)
        }
        Console.output(ref.description)
    }
}

/// Files the PKG installs in /usr/local/share/macos-uvm (examples, bench.sh).
enum SharedFiles {
    static func root() throws -> URL {
        let exe = Executable.url
        var candidates = [exe.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("share/macos-uvm"),
                          URL(fileURLWithPath: "/usr/local/share/macos-uvm")]
        if let env = ProcessInfo.processInfo.environment["UVM_SHARE"] { candidates.insert(URL(fileURLWithPath: env), at: 0) }
        guard let found = candidates.first(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("examples").path) }) else {
            throw UVMError.notFound("macos-uvm shared files (examples); reinstall the PKG")
        }
        return found
    }

    static func examples() -> [String] {
        guard let root = try? root() else { return [] }
        let dirs = (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("examples").path)) ?? []
        return dirs.filter { !$0.hasPrefix(".") }.sorted()
    }
}

struct Bench: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Measure start, share, two-VM, stop and build-cache times for an image on this Mac.",
        discussion: "Runs the installed bench.sh. Starts and deletes its own instances; nothing is left behind.")

    @Option(name: .long, help: "Runs per measurement.") var runs: Int = 5
    @Argument(help: "Image to measure.") var image: String

    func run() async throws {
        try requireMacOS()
        let script = try SharedFiles.root().appendingPathComponent("bench.sh")
        let exe = Executable.url.path
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script.path, image, String(max(1, runs))]
        var env = ProcessInfo.processInfo.environment
        env["UVM"] = exe
        p.environment = env
        try p.run()
        p.waitUntilExit()
        throw ExitCodeError(code: p.terminationStatus)
    }
}
