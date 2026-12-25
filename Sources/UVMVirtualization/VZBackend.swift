#if os(macOS) && arch(arm64)
import Foundation
import UVMCore
import Virtualization

/// Apple's Virtualization.framework, in this process (macOS guests on Apple silicon).
@MainActor
public final class VZBackend: VMBackend {
    public init() {}
    public var name: String { "vz" }
    public var architectures: [String] { [Arch.arm64] }
    public var features: Set<BackendFeature> { Set(BackendFeature.allCases).subtracting([.ports]) }

    public func unavailableReason() -> String? {
        VZVirtualMachine.isSupported ? nil : "Virtualization.framework is not supported on this Mac"
    }

    public func launch(bundle: VMBundle, config: VMConfig, options: LaunchOptions) async throws -> VMHandle {
        var run = RunOptions()
        run.shares = options.shares
        run.graphics = options.graphics
        let runner = try VMRunner(bundle: bundle, config: config, options: run, controlPath: options.controlPath)
        try await runner.start(recovery: options.recovery)
        return runner
    }
}
#endif
