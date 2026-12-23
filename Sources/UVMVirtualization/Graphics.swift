#if os(macOS) && arch(arm64)
import AppKit
import UVMCore
import Virtualization

/// Shows a VM's display in a window (`uvm run --graphics`).
@MainActor
public final class VMWindow: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let onClose: () -> Void

    public init(vm: VZVirtualMachine, title: String, config: VMConfig, onClose: @escaping () -> Void) {
        self.onClose = onClose
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let view = VZVirtualMachineView()
        view.virtualMachine = vm
        view.capturesSystemKeys = true
        view.automaticallyReconfiguresDisplay = true
        let scale = max(1, Double(config.display.pixelsPerInch) / 72)
        let size = NSSize(width: Double(config.display.width) / scale, height: Double(config.display.height) / scale)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = title
        window.contentView = view
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
    }

    public func windowWillClose(_ notification: Notification) {
        onClose()
    }

    /// Runs the AppKit event loop. Never returns; the caller exits the process.
    public static func runEventLoop() -> Never {
        NSApplication.shared.run()
        exit(0)
    }
}
#endif
