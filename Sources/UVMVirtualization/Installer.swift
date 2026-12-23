#if os(macOS) && arch(arm64)
import Foundation
import UVMCore
import Virtualization

public enum RestoreImages {
    /// Resolves an IPSW source (nil = latest supported) to a local file, downloading into the cache.
    public static func resolve(_ source: String?, sha256: String?, paths: UVMPaths,
                               progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let remote: URL
        if let source {
            if source.hasPrefix("http://") || source.hasPrefix("https://") {
                guard let url = URL(string: source) else { throw UVMError.usage("invalid IPSW URL \(source)") }
                remote = url
            } else {
                let url = URL(fileURLWithPath: (source as NSString).expandingTildeInPath)
                guard FileManager.default.fileExists(atPath: url.path) else { throw UVMError.notFound("IPSW \(url.path)") }
                try verify(url, sha256: sha256)
                return url
            }
        } else {
            let image: VZMacOSRestoreImage = try await withCheckedThrowingContinuation { cont in
                VZMacOSRestoreImage.fetchLatestSupported { cont.resume(with: $0) }
            }
            remote = image.url
        }
        try paths.ensure()
        let cached = paths.ipswCache.appendingPathComponent(remote.lastPathComponent)
        if FileManager.default.fileExists(atPath: cached.path) {
            try verify(cached, sha256: sha256)
            return cached
        }
        let downloaded = try await Downloader.download(remote, progress: progress)
        try verify(downloaded, sha256: sha256)
        try? FileManager.default.removeItem(at: cached)
        try FileManager.default.moveItem(at: downloaded, to: cached)
        return cached
    }

    static func verify(_ url: URL, sha256: String?) throws {
        guard let sha256 else { return }
        let actual = try Digest.sha256(file: url)
        guard actual == "sha256:" + sha256.lowercased() || actual == sha256.lowercased() else {
            throw UVMError("IPSW checksum mismatch for \(url.lastPathComponent): \(actual)")
        }
    }

    public static func load(_ url: URL) async throws -> VZMacOSRestoreImage {
        try await withCheckedThrowingContinuation { cont in
            VZMacOSRestoreImage.load(from: url) { cont.resume(with: $0) }
        }
    }
}

final class Downloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<URL, Error>?
    private let progress: @Sendable (Double) -> Void

    init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

    static func download(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let d = Downloader(progress: progress)
        let session = URLSession(configuration: .default, delegate: d, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { cont in
            d.continuation = cont
            session.downloadTask(with: url).resume()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 { progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The file is deleted when this returns, so move it first.
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-\(UUID().uuidString).ipsw")
        do {
            if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
                throw UVMError("IPSW download failed: HTTP \(http.statusCode)")
            }
            try FileManager.default.moveItem(at: location, to: keep)
            continuation?.resume(returning: keep)
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            continuation?.resume(throwing: error)
            continuation = nil
        }
    }
}

/// Creates a fresh VM bundle and installs macOS into it from an IPSW.
@MainActor
public enum MacOSInstall {
    public static func createBundle(at dir: URL, restoreImage: VZMacOSRestoreImage, cpus: Int?, memory: UInt64?,
                                    diskSize: UInt64, display: VMConfig.Display?) throws -> (VMBundle, VMConfig) {
        guard let requirements = restoreImage.mostFeaturefulSupportedConfiguration else {
            throw UVMError("this Mac cannot run the macOS version in this IPSW")
        }
        guard requirements.hardwareModel.isSupported else {
            throw UVMError("the IPSW's hardware model is not supported on this Mac")
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let bundle = VMBundle(url: dir)
        try VMBundle.createSparseFile(at: bundle.diskURL, size: diskSize)
        _ = try VZMacAuxiliaryStorage(creatingStorageAt: bundle.nvramURL, hardwareModel: requirements.hardwareModel,
                                      options: [.allowOverwrite])
        var config = VMConfig(
            cpuCount: max(cpus ?? 4, requirements.minimumSupportedCPUCount),
            memorySize: max(memory ?? 8 * 1024 * 1024 * 1024, requirements.minimumSupportedMemorySize),
            diskSize: diskSize, display: display ?? VMConfig.Display(), agent: false)
        config.hardwareModel = requirements.hardwareModel.dataRepresentation.base64EncodedString()
        config.machineIdentifier = VZMacMachineIdentifier().dataRepresentation.base64EncodedString()
        config.macAddress = VMConfig.randomMACAddress()
        let v = restoreImage.operatingSystemVersion
        config.osVersion = "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        config.osBuild = restoreImage.buildVersion
        config.created = Date()
        try bundle.writeConfig(config)
        return (bundle, config)
    }

    public static func install(bundle: VMBundle, config: VMConfig, ipsw: URL,
                               progress: @escaping (Double) -> Void) async throws {
        let configuration = try VMFactory.configuration(bundle: bundle, config: config, options: RunOptions())
        let vm = VZVirtualMachine(configuration: configuration)
        let installer = VZMacOSInstaller(virtualMachine: vm, restoringFromImageAt: ipsw)
        let ticker = Task { @MainActor in
            while !Task.isCancelled {
                progress(installer.progress.fractionCompleted)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        defer { ticker.cancel() }
        do {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                installer.install { cont.resume(with: $0) }
            }
        } catch {
            throw VMFactory.translate(error)
        }
        progress(1)
        if vm.state == .running || vm.state == .paused {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                vm.stop { _ in cont.resume() }
            }
        }
    }
}
#endif
