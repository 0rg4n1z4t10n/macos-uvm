#if os(macOS) && arch(arm64)
import Foundation
import UVMCore
import Virtualization

public struct RunOptions: Sendable {
    public var shares: [Share] = []
    public var graphics = false
    public var recovery = false
    public init() {}
}

public enum VMFactory {
    /// Builds and validates the Virtualization.framework configuration for a bundle.
    public static func configuration(bundle: VMBundle, config: VMConfig, options: RunOptions) throws -> VZVirtualMachineConfiguration {
        guard let modelText = config.hardwareModel, let modelData = Data(base64Encoded: modelText),
              let model = VZMacHardwareModel(dataRepresentation: modelData)
        else { throw UVMError("image has no valid hardware model") }
        guard model.isSupported else {
            throw UVMError("this Mac cannot run this image's hardware model (it needs a newer macOS host)")
        }
        let platform = VZMacPlatformConfiguration()
        platform.hardwareModel = model
        if let idText = config.machineIdentifier, let idData = Data(base64Encoded: idText),
           let identifier = VZMacMachineIdentifier(dataRepresentation: idData) {
            platform.machineIdentifier = identifier
        } else {
            platform.machineIdentifier = VZMacMachineIdentifier()
        }
        platform.auxiliaryStorage = VZMacAuxiliaryStorage(url: bundle.nvramURL)

        let c = VZVirtualMachineConfiguration()
        c.platform = platform
        c.bootLoader = VZMacOSBootLoader()
        c.cpuCount = clampCPU(config.cpuCount)
        c.memorySize = clampMemory(config.memorySize)

        let attachment = try VZDiskImageStorageDeviceAttachment(
            url: bundle.diskURL, readOnly: false, cachingMode: .automatic, synchronizationMode: .full)
        c.storageDevices = [VZVirtioBlockDeviceConfiguration(attachment: attachment)]

        let net = VZVirtioNetworkDeviceConfiguration()
        net.attachment = VZNATNetworkDeviceAttachment()
        if let mac = config.macAddress, let address = VZMACAddress(string: mac) {
            net.macAddress = address
        }
        c.networkDevices = [net]

        let graphics = VZMacGraphicsDeviceConfiguration()
        graphics.displays = [VZMacGraphicsDisplayConfiguration(
            widthInPixels: config.display.width, heightInPixels: config.display.height,
            pixelsPerInch: config.display.pixelsPerInch)]
        c.graphicsDevices = [graphics]
        // A deliberately small device set: no audio, no USB, nothing the guest
        // has to probe at boot that a headless runner doesn't need.
        c.keyboards = [VZMacKeyboardConfiguration()]
        c.pointingDevices = [VZMacTrackpadConfiguration()]
        c.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
        c.socketDevices = [VZVirtioSocketDeviceConfiguration()]

        let named = options.shares.filter { $0.guestPath == nil }
        if !named.isEmpty {
            let fs = VZVirtioFileSystemDeviceConfiguration(tag: VZVirtioFileSystemDeviceConfiguration.macOSGuestAutomountTag)
            fs.share = share(named)
            c.directorySharingDevices = [fs]
        }
        for share in options.shares where share.guestPath != nil {
            let fs = VZVirtioFileSystemDeviceConfiguration(tag: share.tag)
            fs.share = VZSingleDirectoryShare(directory: VZSharedDirectory(url: URL(fileURLWithPath: share.hostPath), readOnly: share.readOnly))
            c.directorySharingDevices.append(fs)
        }

        try c.validate()
        return c
    }

    static func share(_ shares: [Share]) -> VZMultipleDirectoryShare {
        var dirs: [String: VZSharedDirectory] = [:]
        for share in shares {
            dirs[share.tag] = VZSharedDirectory(url: URL(fileURLWithPath: share.hostPath), readOnly: share.readOnly)
        }
        return VZMultipleDirectoryShare(directories: dirs)
    }

    static func clampCPU(_ n: Int) -> Int {
        max(VZVirtualMachineConfiguration.minimumAllowedCPUCount,
            min(n, VZVirtualMachineConfiguration.maximumAllowedCPUCount, ProcessInfo.processInfo.processorCount))
    }

    static func clampMemory(_ bytes: UInt64) -> UInt64 {
        max(VZVirtualMachineConfiguration.minimumAllowedMemorySize,
            min(bytes, VZVirtualMachineConfiguration.maximumAllowedMemorySize))
    }

    /// Maps Virtualization.framework errors onto the CLI's error codes.
    public static func translate(_ error: Error) -> Error {
        let ns = error as NSError
        if ns.domain == VZErrorDomain, ns.code == VZError.Code.virtualMachineLimitExceeded.rawValue {
            return UVMError.vmLimit("this Mac is already running the maximum number of macOS VMs (2)")
        }
        return error
    }
}
#endif
