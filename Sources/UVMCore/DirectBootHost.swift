import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// What differs between the direct boot on Intel Macs (vmm/tools/uvm-start.c, bases from vmm/ci/mkbase.sh) and on
/// Apple silicon (uvm-start from arm64-boot-test, which makes its own base with --make-base).
public enum DirectBootHost {
    /// The folder in libexec/macos-uvm that holds uvm-start for Apple silicon and the programs it needs beside it.
    public static let partsFolder = "arm64"
    /// uvm-start --make-base leaves the disk under this name, and takes it under this name for a start.
    public static let arm64Image = "base.img"
    /// What uvm-start reads beside the image it starts (after resolving links).
    public static let arm64BaseFiles = ["kernel.raw", "kernel-placed.raw", "kernel-places.raw", "devicetree.raw", "base-trust.raw", "base-volume.txt"]
    /// Where a Mac's Apple silicon base is made, in uvm's cache. uvm-start keeps its downloads there.
    public static let arm64BaseFolder = "bases/arm64"
    public static let arm64Download = "1.7 GB"
    public static let arm64DiskUse = "5.4 GB"
    public static let minimumMacOS = 15

    public static func guestArch(host: String) -> String { Arch.normalize(host) }

    public static func guestArch(layout: String?) -> String { layout == BaseImage.arm64Direct ? Arch.arm64 : Arch.amd64 }

    public static func isDirect(layout: String?) -> Bool { layout == BaseImage.hfsKCBoot || layout == BaseImage.arm64Direct }

    public static func checkGuest(arch: String, host: String) throws {
        let guest = Arch.normalize(arch), want = guestArch(host: host)
        guard guest == want else {
            if want == Arch.arm64 { throw UVMError("the vmm backend on Apple silicon runs arm64 guests; this image is \(arch)") }
            throw UVMError("the vmm backend runs amd64 guests; this image is \(arch)")
        }
    }

    /// The uvm-start programs to try, in order.
    public static func startCandidates(host: String, environment: [String: String], executableDirectory: URL,
                                       coreDirectory: URL?) -> [URL] {
        var candidates: [URL] = []
        if let env = environment["UVM_START"] { candidates.append(URL(fileURLWithPath: env)) }
        if guestArch(host: host) == Arch.arm64 {
            return candidates + [executableDirectory.appendingPathComponent("../libexec/macos-uvm/\(partsFolder)/uvm-start").standardizedFileURL,
                                 URL(fileURLWithPath: "/usr/local/libexec/macos-uvm/\(partsFolder)/uvm-start")]
        }
        if let coreDirectory { candidates.append(coreDirectory.appendingPathComponent("uvm-start")) }
        return candidates + [executableDirectory.appendingPathComponent("../libexec/macos-uvm/uvm-start").standardizedFileURL,
                             URL(fileURLWithPath: "/usr/local/libexec/macos-uvm/uvm-start")]
    }

    public static func arm64UnavailableReason(macOSMajor: Int, insideVM: Bool, startFound: Bool) -> String? {
        if macOSMajor < minimumMacOS { return "needs macOS \(minimumMacOS) or later on Apple silicon" }
        if insideVM { return "needs a Mac that is not itself a VM (GitHub's Apple silicon runners are VMs)" }
        if !startFound { return "uvm-start for Apple silicon is not installed (libexec/macos-uvm/\(partsFolder)/uvm-start, or set UVM_START)" }
        return nil
    }

    /// The layout a base gets on this host. On Intel it is exactly what it always was; Apple silicon has only its own.
    public static func baseLayout(want: BaseImage?, host: String, intelDefault: () -> String) throws -> String {
        if guestArch(host: host) == Arch.arm64 {
            if let layout = want?.layout, layout != BaseImage.arm64Direct {
                throw UVMError("this image's base (\(layout)) is for Intel Macs; on Apple silicon rebuild it on `from: recovery`")
            }
            return BaseImage.arm64Direct
        }
        if want?.layout == BaseImage.arm64Direct {
            throw UVMError("this image's base is for Apple silicon (arm64); on an Intel Mac rebuild it on `from: recovery`")
        }
        return want?.layout ?? (want == nil ? intelDefault() : BaseImage.apfsOpenCore)
    }

    /// What uvm prints before it runs uvm-start --make-base.
    public static func makeBaseNotice(directory: URL, alreadyMade: Bool) -> String {
        if alreadyMade {
            return "checking the Apple silicon base in \(directory.path) (uvm-start --make-base: nothing is downloaded when it is current); images built on it are arm64"
        }
        return "making the Apple silicon base in \(directory.path): uvm-start --make-base downloads \(arm64Download) from Apple once " +
            "and uses about \(arm64DiskUse) on disk; no administrator password; images built on it are arm64 and run on Apple silicon only"
    }

    public static func makeBaseArguments(uvmStart: URL, directory: URL) -> [String] {
        [uvmStart.path, "--make-base", directory.path]
    }

    /// A folder that uvm-start --make-base finished: base.img and every file a start reads beside it.
    public static func isArm64Base(_ directory: URL) -> Bool {
        let fm = FileManager.default
        return ([arm64Image] + arm64BaseFiles).allSatisfy { fm.fileExists(atPath: directory.appendingPathComponent($0).path) }
    }

    /// The base's identity: Apple's recovery system that --make-base decrypted (base.dmg), the version from complete.txt,
    /// and the recipe (base-recipe.txt, which names our guest programs). Hashing base.dmg is done once for each recipe and file.
    public static func arm64Base(directory: URL) throws -> BaseImage {
        let fm = FileManager.default
        let dmg = directory.appendingPathComponent("base.dmg")
        let recipeFile = directory.appendingPathComponent("base-recipe.txt")
        guard isArm64Base(directory) else { throw UVMError("uvm-start --make-base left no complete base in \(directory.path)") }
        guard let recipeText = try? String(contentsOf: recipeFile, encoding: .utf8) else {
            throw UVMError.notFound("base-recipe.txt in \(directory.path)")
        }
        guard let attributes = try? fm.attributesOfItem(atPath: dmg.path) else {
            throw UVMError("\(dmg.path) is missing, so the base can't be named; delete \(directory.path) and make it again")
        }
        let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = [recipeText, String(size), String(format: "%.3f", modified)].joined(separator: "\n")
        let record = directory.appendingPathComponent("base.json"), recordKey = directory.appendingPathComponent("base-key.txt")
        if (try? String(contentsOf: recordKey, encoding: .utf8)) == key, let base = try? JSON.read(BaseImage.self, from: record) {
            return base
        }
        let (version, build) = restoreVersion(complete: (try? String(contentsOf: directory.appendingPathComponent("complete.txt"), encoding: .utf8)) ?? "")
        let sha = String(try Digest.sha256(file: dmg).dropFirst("sha256:".count))
        let recipe = String(Digest.sha256(Data(recipeText.utf8)).dropFirst("sha256:".count))
        let base = BaseImage(sha256: sha, size: size, osVersion: version, osBuild: build, recipe: recipe, layout: BaseImage.arm64Direct)
        try JSON.write(base, to: record)
        try Data(key.utf8).write(to: recordKey)
        return base
    }

    /// "image version 27.3.1 build 26C91, 1712 MB downloaded" (complete.txt).
    public static func restoreVersion(complete: String) -> (String?, String?) {
        let words = complete.replacingOccurrences(of: ",", with: " ").split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        func after(_ word: String) -> String? {
            guard let i = words.firstIndex(of: word), i + 1 < words.count, words[i + 1] != "(null)" else { return nil }
            return words[i + 1]
        }
        return (after("version"), after("build"))
    }

    /// Clones a made base into a bundle: base.img as disk.img, the files beside it into boot/. Every instance clones
    /// both from its image; the base is attached read-only, so the clones stay shared.
    public static func installArm64(base directory: URL, into bundle: VMBundle) throws {
        let fm = FileManager.default
        try fm.copyItem(at: directory.appendingPathComponent(arm64Image), to: bundle.diskURL)
        try? fm.removeItem(at: bundle.bootDirectory)
        try fm.createDirectory(at: bundle.bootDirectory, withIntermediateDirectories: true)
        for name in arm64BaseFiles {
            try fm.copyItem(at: directory.appendingPathComponent(name), to: bundle.bootDirectory.appendingPathComponent(name))
        }
    }

    public static func arm64StartImageURL(bundle: VMBundle) -> URL { bundle.bootDirectory.appendingPathComponent(arm64Image) }

    /// The IMAGE for uvm-start: disk.img linked into boot/, beside the files it reads. uvm-start resolves links of the
    /// image before it looks beside it, so this has to be a hard link (or a clone), not a symbolic one.
    public static func arm64StartImage(bundle: VMBundle) throws -> URL {
        let image = arm64StartImageURL(bundle: bundle)
        unlink(image.path)
        if link(bundle.diskURL.path, image.path) != 0 {
            try FileManager.default.copyItem(at: bundle.diskURL, to: image)
        }
        return image
    }

    /// Intel's uvm-start pauses on SIGUSR1; the one for Apple silicon has no pause, and the signal would end it.
    public static func canPause(host: String) -> Bool { guestArch(host: host) == Arch.amd64 }

    /// Remaking a layer keeps its owners with sudo on Intel. On Apple silicon nothing of uvm asks for a password:
    /// the layer is read with owners ignored and made as this user.
    public static func layerRemakeNeedsAdministrator(host: String) -> Bool { guestArch(host: host) == Arch.amd64 }
}
