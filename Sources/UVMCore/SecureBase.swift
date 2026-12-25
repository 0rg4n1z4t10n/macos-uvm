import Foundation

/// `uvm run --secure` and `secure: true`: the stock kernel's security checks, on a base made for them (mkbase.sh SECURE=1).
/// A VM that asks for them and lacks that base doesn't start, rather than start with fewer checks.
public enum SecureBase {
    /// mkbase.sh SECURE=1 writes it beside the base; uvm keeps it in the image's boot/ and the VM's run folder.
    public static let marker = "secure-base"
    /// Asked for one run with `uvm run --secure`, which sets it for the backend.
    public static let runEnvironment = "UVM_VMM_SECURE"

    public static let howToGetOne = "build the image with `secure: true` in uvm.yaml: uvm then makes a second base for it on this Mac, with Apple's signature on the recovery image checked"

    public static func requested(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment[runEnvironment] == "1"
    }

    /// Whether the image may be asked for the checks at all, before anything is cloned or started.
    public static func refusal(config: VMConfig) -> String? {
        guard let base = config.base, base.kind == BaseImage.appleRecovery else {
            return "--secure is for images on Apple's recovery base on Intel Macs; this image has none"
        }
        guard base.layout == BaseImage.hfsKCBoot else {
            return "--secure needs a base that starts its kernel directly (\(BaseImage.hfsKCBoot)); this image's base is \(base.layout ?? BaseImage.apfsOpenCore)"
        }
        guard base.secure == true else {
            return "this image's base isn't made for the stock kernel's security checks, so --secure would start it with fewer checks than it asks for; \(howToGetOne)"
        }
        return nil
    }

    /// What uvm-start gets for the checks. `wanted`: the image was built with `secure: true` or the run asks for it;
    /// `hasMarker`: the image's boot files hold secure-base.
    public static func startEnvironment(wanted: Bool, hasMarker: Bool, codeSigningChecks: Bool) throws -> [String: String] {
        if wanted {
            guard hasMarker else {
                throw UVMError("the stock kernel's security checks were asked for, but this image's base has no \(marker) mark, so it isn't made for them and the VM would start with fewer checks; \(howToGetOne), or pull it again if it was", code: .usage, tag: "no-secure-base")
            }
            return [runEnvironment: "1", "UVM_VMM_AMFI": "1"]
        }
        return codeSigningChecks ? ["UVM_VMM_AMFI": "1"] : [:]
    }

    /// Apple's chunklist for a BaseSystem.dmg: beside it, with the same name.
    public static func chunklist(for dmg: URL) -> URL {
        dmg.deletingPathExtension().appendingPathExtension("chunklist")
    }

    /// Checks Apple's signature on the chunklist and the image against it, for mkbase.sh's BaseSystem.origin.
    public static func recoveryOrigin(dmg: URL, sha256: String) throws -> String {
        try recoveryOrigin(dmg: dmg, sha256: sha256, modulus: AppleRecovery.appleEFIROMKey)
    }

    static func recoveryOrigin(dmg: URL, sha256: String, modulus: [UInt8]) throws -> String {
        let list = chunklist(for: dmg)
        guard let data = try? Data(contentsOf: list) else {
            throw UVMError("a secure base needs Apple's chunklist beside the recovery image (\(list.path)), to check Apple's signature on it; it is missing")
        }
        do {
            let chunks = try AppleRecovery.Chunklist(data: data)
            try chunks.verifySignature(modulus: modulus)
            try chunks.verify(fileAt: dmg)
        } catch {
            throw UVMError("the recovery image \(dmg.lastPathComponent) doesn't pass the check of Apple's signature, so no secure base is made from it: \(error)")
        }
        return "BaseSystem.dmg sha256 \(sha256), Apple's signature on its chunklist checked"
    }
}

/// What names a direct-boot base that a Mac makes: mkbase.sh's settings and the files of the vmm tree it runs, hashed.
public enum BaseRecipe {
    public static let flags = ["WARMLIST": "0", "CACHE_HASHES": "code"]

    /// SECURE=1 gives a secure base its own recipe, so its own folder beside the default one.
    public static func flags(secure: Bool) -> [String: String] {
        secure ? flags.merging(["SECURE": "1"], uniquingKeysWith: { a, _ in a }) : flags
    }

    /// What mkbase.sh signs the library cache with for these flags: SECURE=1 makes it CACHE_HASHES=all.
    public static func cacheHashes(secure: Bool) -> String {
        secure ? "all" : flags["CACHE_HASHES"] ?? "code"
    }

    /// Files and folders of the vmm tree that go into the base.
    public static let inputs = ["ci/mkbase.sh", "ci/get-basesystem.sh"]
        + ["volumes.py", "com.github.uvm.agent.plist", "com.github.uvm.net.plist", "com.github.uvm.dns.plist", "datavolume.sh", "rc.cdrom.sh"].map { "recovery/" + $0 }
        + ["hostbase", "guest"]

    public static func hash(secure: Bool, files: [(path: String, sha256: String)]) -> String {
        let parts = ["layout=\(BaseImage.hfsKCBoot)"] + flags(secure: secure).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
            + files.map { $0.path + ":" + $0.sha256 }
        return String(Digest.sha256(Data(parts.joined(separator: "\n").utf8)).dropFirst("sha256:".count))
    }

    public static func folderName(sha256: String, recipe: String) -> String {
        "\(sha256)-\(recipe.prefix(16))"
    }
}
