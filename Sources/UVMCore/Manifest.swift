import Foundation
import Yams

/// A build manifest (uvm.yaml or Uvmfile).
///
/// ```yaml
/// apiVersion: uvm/v1alpha1   # optional
/// kind: Image                # optional
/// from: ipsw:latest          # or ipsw:<url|path>, disk:<bundle dir>, recovery[:<macOS version>][@sha256:<hex>], host[:full|:small], or an image reference
/// cpus: 4
/// memory: 8GiB
/// disk: 80GiB
/// display: 1920x1200
/// user: { name: admin, password: admin, autologin: true }
/// sip: disabled              # turn System Integrity Protection off (via recoveryOS)
/// code-signing-checks: true # recovery base on Intel: the kernel checks code signatures as on a Mac (off by default)
/// boot-args: [debug=0x100]   # recovery or host base: kernel boot arguments added at every start (uvm run --boot-arg adds more)
/// services: [runner]         # recovery base: layers of Apple's services by recipe (vmm/recovery/services), made on each Mac, never pushed
/// layer: { name: tools, writable: true }  # recovery base: the layer; writable gives each VM its own clone, read-write
/// recovery:                  # optional keystroke script for that, replaces the built-in ones
///   - wait 45
///   - key cmd+shift+t
///   - type csrutil disable
/// env: { CI: "true" }
/// ports: ["8080:80"]         # what `uvm run` publishes and shares on this Mac without being asked, written as for
/// volumes: [".:/src:ro"]     # its -p and -v; relative to this file, and not part of what is pushed
/// labels: { org.opencontainers.image.source: https://github.com/... }
/// provision:
///   - run: softwareupdate --install-rosetta --agree-to-license
///   - script: ./scripts/install-tools.sh
///     env: { TOOL_VERSION: "1.2" }
///     user: admin           # default root
///   - copy: { src: ./files, dst: /usr/local/share/files }
///   - disable: [system/com.apple.Siri.agent, user/com.apple.photoanalysisd]
///   - offline: ./strip.sh   # runs on the host with the guest's Data volume at $UVM_DATA (VM off, sudo)
///   - reboot: true
/// ```
///
/// `offline` and `disable` steps are how a minimal base is made: they remove or
/// turn off services before the image is ever booted for real.
public struct BuildManifest: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        /// Install from a restore image. nil means the latest one supported by the host.
        case ipsw(String?, sha256: String?)
        case image(ImageReference)
        /// A directory with config.json, disk.img and nvram.bin made elsewhere.
        case bundle(String)
        /// macOS recovery (Intel), fetched by this Mac from Apple; `disk` sizes the data disk,
        /// the only disk that is kept and pushed.
        case recovery(version: String?, sha256: String?)
        /// This Mac's own macOS (Intel): "full", all of its system volume, or "small", the command line tools.
        case host(selection: String)
    }

    public struct User: Equatable, Sendable {
        public var name: String = "admin"
        public var password: String = "admin"
        public var autologin: Bool = true
        public init() {}
    }

    public enum Step: Equatable, Sendable {
        case run(command: String, env: [String: String], user: String?)
        case script(path: String, args: [String], env: [String: String], user: String?)
        case copy(src: String, dst: String, user: String?)
        case reboot
        /// Turns launchd jobs off persistently (`launchctl disable`).
        /// Labels are "system/<label>" or "user/<label>" (for the image's user); bare labels mean system.
        case disable(labels: [String])
        /// Host-side script run against the guest's Data volume while the VM is off.
        case offline(script: String?, command: String?, env: [String: String])
    }

    public var source: Source
    public var cpus: Int?
    public var memory: UInt64?
    public var disk: UInt64?
    public var display: VMConfig.Display?
    public var user: User
    public var env: [String: String]
    public var labels: [String: String]
    public var run = RunDefaults()
    public var steps: [Step]
    /// nil leaves SIP as the base has it; false turns it off.
    public var sipEnabled: Bool?
    /// Recovery base on Intel: true keeps the stock kernel's security checks, which the fast start turns off.
    public var secure = false
    /// Recovery base on Intel: the kernel checks code signatures as on a Mac; they are off by default for speed.
    public var codeSigningChecks = false
    /// Custom recoveryOS keystroke script ("wait N", "key COMBO", "type TEXT").
    public var recoveryScript: [String]?
    /// Directory relative paths are resolved against.
    public var baseDirectory: URL
    /// The disk a recovery-based build writes, and what it adds to the guest (uvm-layer.json, vmm/guest/README.md).
    public var layer = Layer()
    /// Recovery base: recipes of Apple's services whose layer each Mac makes for itself (ServiceLayers).
    public var services: [String] = []
    /// Recovery or host base: kernel boot arguments added at every start.
    public var bootArguments: [String] = []

    public struct Layer: Equatable, Sendable {
        public var name = "uvmdata"
        public var path: [String] = []
        public var services: [String] = []
        public var order: Int?
        /// Each VM gets its own clone of the layer, attached read-write and thrown away with it.
        public var writable = false

        public init() {}

        /// The layer's uvm-layer.json, or nil when it adds nothing.
        public var descriptor: Data? {
            guard !path.isEmpty || !services.isEmpty || order != nil else { return nil }
            var object: [String: Any] = [:]
            if let order { object["order"] = order }
            if !path.isEmpty { object["path"] = path }
            if !services.isEmpty { object["services"] = services }
            return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        }

        static func parse(_ node: Any) throws -> Layer {
            guard let map = node as? [String: Any] else { throw UVMError.usage("layer must be a mapping") }
            if let unknown = map.keys.first(where: { !["name", "path", "services", "order", "writable"].contains($0) }) {
                throw UVMError.usage("unknown key layer.\(unknown)")
            }
            var layer = Layer()
            if let name = map["name"] {
                layer.name = "\(name)"
                guard !layer.name.isEmpty, layer.name.count <= 27,
                      layer.name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ".") }),
                      !layer.name.hasPrefix(".")
                else { throw UVMError.usage("layer.name is a volume name: up to 27 letters, digits, '-', '_' or '.'") }
                guard layer.name != ServiceLayers.volumeName else { throw UVMError.usage("layer.name \(layer.name) is the volume of Apple's services") }
            }
            func paths(_ key: String) throws -> [String] {
                guard let value = map[key] else { return [] }
                let list = (value as? [Any])?.map { "\($0)" } ?? ["\(value)"]
                for p in list where p.isEmpty || p.hasPrefix("/") || p.contains(":") || p.split(separator: "/").contains("..") {
                    throw UVMError.usage("layer.\(key): '\(p)' must be a path inside the layer (no leading /, no .., no :)")
                }
                return list
            }
            layer.path = try paths("path")
            layer.services = try paths("services")
            if let order = map["order"] {
                guard let n = Int("\(order)"), (0...999).contains(n) else { throw UVMError.usage("layer.order is 0 to 999") }
                layer.order = n
            }
            if let writable = map["writable"] { layer.writable = try BuildManifest.bool(writable, "layer.writable") }
            return layer
        }
    }

    public static let defaultFileNames = ["uvm.yaml", "uvm.yml", "Uvmfile"]

    public static func load(from url: URL) throws -> BuildManifest {
        let text: String
        do {
            text = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw UVMError.notFound("manifest \(url.path)")
        }
        return try parse(text, baseDirectory: url.deletingLastPathComponent())
    }

    public static func find(in directory: URL) -> URL? {
        for name in defaultFileNames {
            let url = directory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    public static func parse(_ text: String, baseDirectory: URL) throws -> BuildManifest {
        let node: Any?
        do {
            node = try Yams.load(yaml: text)
        } catch {
            throw UVMError.usage("manifest is not valid YAML: \(error)")
        }
        guard let root = node as? [String: Any] else {
            throw UVMError.usage("manifest must be a YAML mapping")
        }
        let known: Set<String> = ["apiVersion", "kind", "from", "cpus", "memory", "disk", "display", "user",
                                  "env", "labels", "provision", "metadata", "sip", "recovery", "layer", "code-signing-checks", "ports", "volumes", "services", "boot-args"]
        let from = root["from"].map { "\($0)" } ?? ""
        if from == "host" || from.hasPrefix("host:"), root["services"] != nil || (root["layer"] as? [String: Any])?["services"] != nil {
            throw UVMError.usage("services: doesn't work with from: host yet, because macOS's launchd can't take over in such a VM; use from: recovery")
        }
        if let unknown = root.keys.first(where: { !known.contains($0) }) {
            throw UVMError.usage("unknown manifest key '\(unknown)'")
        }
        if let kind = root["kind"] as? String, kind != "Image" {
            throw UVMError.usage("unsupported manifest kind '\(kind)'")
        }

        guard let fromText = root["from"].map({ "\($0)" }), !fromText.isEmpty else {
            throw UVMError.usage("manifest needs 'from' (ipsw:latest, ipsw:<url or path>, or an image reference)")
        }
        let source: Source
        if fromText == "ipsw" || fromText.hasPrefix("ipsw:") {
            var value = fromText == "ipsw" ? "latest" : String(fromText.dropFirst(5))
            var sha: String?
            if let hash = value.range(of: "#sha256=") {
                sha = String(value[hash.upperBound...])
                value = String(value[..<hash.lowerBound])
            }
            source = .ipsw(value == "latest" || value.isEmpty ? nil : value, sha256: sha)
        } else if fromText.hasPrefix("disk:") {
            source = .bundle(String(fromText.dropFirst(5)))
        } else if fromText == "recovery" || fromText.hasPrefix("recovery:") || fromText.hasPrefix("recovery@") {
            var rest = Substring(fromText.dropFirst("recovery".count))
            var sha: String?
            if let at = rest.range(of: "@sha256:") {
                sha = rest[at.upperBound...].lowercased()
                rest = rest[..<at.lowerBound]
                guard sha!.count == 64, sha!.allSatisfy({ $0.isHexDigit }) else {
                    throw UVMError.usage("recovery@sha256: needs 64 hex digits")
                }
            }
            let version = rest.hasPrefix(":") && rest.count > 1 ? String(rest.dropFirst()) : nil
            if let version { _ = try RecoveryCatalog.Request(version) }
            source = .recovery(version: version, sha256: sha)
        } else if fromText == "host" || fromText.hasPrefix("host:") {
            let selection = fromText == "host" ? "full" : String(fromText.dropFirst("host:".count))
            guard ["full", "small"].contains(selection) else {
                throw UVMError.usage("from: host takes full (all of this Mac's macOS) or small (its command line tools)")
            }
            source = .host(selection: selection)
        } else {
            source = .image(try ImageReference(parsing: fromText))
        }

        var manifest = BuildManifest(source: source, cpus: nil, memory: nil, disk: nil, display: nil,
                                     user: User(), env: [:], labels: [:], steps: [], sipEnabled: nil,
                                     recoveryScript: nil, baseDirectory: baseDirectory)
        if let cpus = root["cpus"] {
            guard let n = Int("\(cpus)"), n > 0 else { throw UVMError.usage("cpus must be a positive integer") }
            manifest.cpus = n
        }
        if let memory = root["memory"] { manifest.memory = try ByteSize.parse("\(memory)") }
        if let disk = root["disk"] { manifest.disk = try ByteSize.parse("\(disk)") }
        if let display = root["display"] { manifest.display = try VMConfig.Display.parse("\(display)") }
        if let user = root["user"] {
            guard let map = user as? [String: Any] else { throw UVMError.usage("user must be a mapping") }
            if let name = map["name"] { manifest.user.name = "\(name)" }
            if let password = map["password"] { manifest.user.password = "\(password)" }
            if let autologin = map["autologin"] { manifest.user.autologin = try bool(autologin, "user.autologin") }
        }
        if let sip = root["sip"] {
            switch "\(sip)".lowercased() {
            case "disabled", "off", "false": manifest.sipEnabled = false
            case "enabled", "on", "true": manifest.sipEnabled = true
            default: throw UVMError.usage("sip must be disabled or enabled")
            }
            if manifest.sipEnabled == true {
                throw UVMError.usage("sip: enabled is the default for new installs; only `sip: disabled` is supported")
            }
        }
        if let checks = root["code-signing-checks"] { manifest.codeSigningChecks = try bool(checks, "code-signing-checks") }
        if let recovery = root["recovery"] {
            guard let list = recovery as? [Any] else { throw UVMError.usage("recovery must be a list of steps") }
            manifest.recoveryScript = list.map { "\($0)" }
        }
        if let layer = root["layer"] {
            switch source {
            case .recovery, .host: break
            default: throw UVMError.usage("layer: is for images built from recovery or host")
            }
            manifest.layer = try Layer.parse(layer)
        }
        if let args = root["boot-args"] {
            switch source {
            case .recovery, .host: break
            default: throw UVMError.usage("boot-args: is for images built from recovery or host")
            }
            if let list = args as? [Any] { manifest.bootArguments = list.map { "\($0)" } }
            else { manifest.bootArguments = "\(args)".split(whereSeparator: \.isWhitespace).map(String.init) }
            try DirectBoot.validateBootArguments(manifest.bootArguments)
        }
        if let services = root["services"] {
            guard case .recovery = source else { throw UVMError.usage("services: is for images built from recovery") }
            guard let list = services as? [Any] else { throw UVMError.usage("services must be a list of recipe names") }
            manifest.services = list.map { "\($0)" }
            try ServiceLayers.validate(names: manifest.services)
        }
        manifest.env = try stringMap(root["env"], "env")
        manifest.labels = try stringMap(root["labels"], "labels")
        manifest.run.ports = try strings(text, "ports").flatMap(PublishedPort.parse)
        manifest.run.shares = try strings(text, "volumes").map { try Share.parse($0, relativeTo: baseDirectory) }
        if !manifest.run.shares.isEmpty, case .recovery = source {
            throw UVMError.usage("volumes: isn't available yet for images on the macOS recovery base; copy files in with a copy: step or `uvm cp`")
        }

        if let provision = root["provision"] {
            guard let list = provision as? [Any] else { throw UVMError.usage("provision must be a list") }
            for (i, item) in list.enumerated() {
                manifest.steps.append(try parseStep(item, index: i))
            }
        }
        return manifest
    }

    private static func parseStep(_ item: Any, index: Int) throws -> Step {
        let where_ = "provision[\(index)]"
        if let s = item as? String { return .run(command: s, env: [:], user: nil) }
        guard let map = item as? [String: Any] else { throw UVMError.usage("\(where_) must be a mapping") }
        let env = try stringMap(map["env"], "\(where_).env")
        let user = map["user"].map { "\($0)" }
        if let run = map["run"] {
            return .run(command: "\(run)", env: env, user: user)
        }
        if let script = map["script"] {
            var args: [String] = []
            if let a = map["args"] {
                guard let list = a as? [Any] else { throw UVMError.usage("\(where_).args must be a list") }
                args = list.map { "\($0)" }
            }
            return .script(path: "\(script)", args: args, env: env, user: user)
        }
        if let copy = map["copy"] {
            guard let c = copy as? [String: Any], let src = c["src"], let dst = c["dst"] else {
                throw UVMError.usage("\(where_).copy needs src and dst")
            }
            return .copy(src: "\(src)", dst: "\(dst)", user: user)
        }
        if let reboot = map["reboot"], try bool(reboot, "\(where_).reboot") {
            return .reboot
        }
        if let disable = map["disable"] {
            let labels: [String]
            if let list = disable as? [Any] { labels = list.map { "\($0)" } } else { labels = ["\(disable)"] }
            for label in labels {
                let parts = label.split(separator: "/", maxSplits: 1)
                if parts.count == 2, !["system", "user"].contains(parts[0]) {
                    throw UVMError.usage("\(where_).disable: '\(label)' must be system/<label>, user/<label> or a bare label")
                }
            }
            return .disable(labels: labels)
        }
        if let offline = map["offline"] {
            let text = "\(offline)"
            // A single line that names a file is a script; anything else is inline shell.
            if !text.contains("\n"), text.hasSuffix(".sh") || text.hasPrefix("./") || text.hasPrefix("../") || text.hasPrefix("/") {
                return .offline(script: text, command: nil, env: env)
            }
            return .offline(script: nil, command: text, env: env)
        }
        throw UVMError.usage("\(where_) must have one of run, script, copy, disable, offline or reboot")
    }

    private static func bool(_ value: Any, _ name: String) throws -> Bool {
        if let b = value as? Bool { return b }
        switch "\(value)".lowercased() {
        case "true", "yes", "1": return true
        case "false", "no", "0": return false
        default: throw UVMError.usage("\(name) must be true or false")
        }
    }

    /// A list as it was written: YAML would read 2222:22 as a number in base 60.
    private static func strings(_ yaml: String, _ key: String) throws -> [String] {
        guard let node = try Yams.compose(yaml: yaml)?.mapping?[Node(key)] else { return [] }
        guard let list = node.sequence?.map(\.scalar?.string), !list.contains(nil) else {
            throw UVMError.usage("\(key) must be a list of strings")
        }
        return list.compactMap { $0 }
    }

    private static func stringMap(_ value: Any?, _ name: String) throws -> [String: String] {
        guard let value else { return [:] }
        guard let map = value as? [String: Any] else { throw UVMError.usage("\(name) must be a mapping") }
        return map.mapValues { "\($0)" }
    }

    public func resolve(_ path: String) -> URL {
        if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        if path.hasPrefix("~") { return URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }
        return baseDirectory.appendingPathComponent(path).standardizedFileURL
    }
}

extension BuildManifest {
    public var layerSize: UInt64 { disk ?? 2 * 1024 * 1024 * 1024 }

    /// The config a recovery-based build starts its VM with: the layer is written in place.
    public func recoveryBuildConfig(base: BaseImage) -> VMConfig {
        var config = VMConfig(cpuCount: cpus ?? 4, memorySize: memory ?? 4 * 1024 * 1024 * 1024,
                              diskSize: 0, display: display ?? VMConfig.Display(width: 1280, height: 800, pixelsPerInch: 72),
                              defaultUser: "root", agent: true)
        config.arch = Arch.amd64
        config.base = base
        if codeSigningChecks { config.codeSigningChecks = true }
        config.osVersion = base.osVersion
        config.osBuild = base.osBuild
        config.disks = [DiskSpec(name: layer.name, size: layerSize)]
        if !services.isEmpty { config.services = services }
        if !bootArguments.isEmpty { config.bootArguments = bootArguments }
        config.labels = labels
        config.created = nil
        return config
    }

    /// The image's disks once built: read-only, or the writable layer as each VM's own clone.
    public func recoveryImageDisks(_ disks: [DiskSpec]) -> [DiskSpec] {
        disks.map { disk in
            layer.writable && disk.name == layer.name
                ? DiskSpec(name: disk.name, size: disk.size, readOnly: false, ephemeral: true)
                : DiskSpec(name: disk.name, size: disk.size, readOnly: true)
        }
    }
}
