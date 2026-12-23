// vzefi: boot a VM with Virtualization.framework's EFI boot loader (works on
// Intel and Apple silicon hosts) and record what happens. Used to test whether
// Apple's own VMM can run OpenCore and an x86_64 macOS guest on Intel Macs.
//
// vzefi --vars FILE [--disk PATH[,ro][,nvme|,usb|,virtio]]... [--console FILE]
//       [--cpus N] [--mem MiB] [--seconds N] [--shots DIR] [--window]
import AppKit
import Foundation
import Virtualization

struct Opts {
    var vars = "efivars.bin"
    var disks: [(String, Bool, String)] = []
    var console: String?
    var cpus = 4
    var mem: UInt64 = 4096
    var seconds = 120.0
    var shots: String?
    var window = false
}

func parse() -> Opts {
    var o = Opts()
    var it = CommandLine.arguments.dropFirst().makeIterator()
    while let a = it.next() {
        switch a {
        case "--vars": o.vars = it.next()!
        case "--disk":
            let parts = it.next()!.split(separator: ",").map(String.init)
            o.disks.append((parts[0], parts.contains("ro"),
                            parts.first(where: { ["nvme", "usb", "virtio"].contains($0) }) ?? "virtio"))
        case "--console": o.console = it.next()!
        case "--cpus": o.cpus = Int(it.next()!)!
        case "--mem": o.mem = UInt64(it.next()!)!
        case "--seconds": o.seconds = Double(it.next()!)!
        case "--shots": o.shots = it.next()!
        case "--window": o.window = true
        default: FileHandle.standardError.write("unknown option \(a)\n".data(using: .utf8)!); exit(2)
        }
    }
    return o
}

let t0 = Date()
func log(_ s: String) {
    print(String(format: "%8.3f ", Date().timeIntervalSince(t0)) + s)
    fflush(stdout)
}

let o = parse()
let cfg = VZVirtualMachineConfiguration()
cfg.cpuCount = o.cpus
cfg.memorySize = o.mem << 20
cfg.platform = VZGenericPlatformConfiguration()
let varsURL = URL(fileURLWithPath: o.vars)
let store: VZEFIVariableStore
do {
    store = FileManager.default.fileExists(atPath: o.vars)
        ? VZEFIVariableStore(url: varsURL)
        : try VZEFIVariableStore(creatingVariableStoreAt: varsURL)
} catch { log("EFI variable store: \(error)"); exit(1) }
let loader = VZEFIBootLoader()
loader.variableStore = store
cfg.bootLoader = loader

var storage: [VZStorageDeviceConfiguration] = []
var usb: [VZUSBDeviceConfiguration] = []
for (path, ro, bus) in o.disks {
    do {
        let att = try VZDiskImageStorageDeviceAttachment(url: URL(fileURLWithPath: path), readOnly: ro)
        switch bus {
        case "nvme": storage.append(VZNVMExpressControllerDeviceConfiguration(attachment: att))
        case "usb": usb.append(VZUSBMassStorageDeviceConfiguration(attachment: att))
        default: storage.append(VZVirtioBlockDeviceConfiguration(attachment: att))
        }
        log("disk \(path) bus=\(bus) ro=\(ro)")
    } catch { log("disk \(path): \(error)"); exit(1) }
}
cfg.storageDevices = storage
if !usb.isEmpty {
    let xhci = VZXHCIControllerConfiguration()
    xhci.usbDevices = usb
    cfg.usbControllers = [xhci]
}

let gfx = VZVirtioGraphicsDeviceConfiguration()
gfx.scanouts = [VZVirtioGraphicsScanoutConfiguration(widthInPixels: 1280, heightInPixels: 800)]
cfg.graphicsDevices = [gfx]
cfg.keyboards = [VZUSBKeyboardConfiguration()]
cfg.pointingDevices = [VZUSBScreenCoordinatePointingDeviceConfiguration()]
let net = VZVirtioNetworkDeviceConfiguration()
net.attachment = VZNATNetworkDeviceAttachment()
cfg.networkDevices = [net]
cfg.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
cfg.socketDevices = [VZVirtioSocketDeviceConfiguration()]
if let c = o.console {
    FileManager.default.createFile(atPath: c, contents: nil)
    let port = VZVirtioConsoleDeviceSerialPortConfiguration()
    port.attachment = VZFileHandleSerialPortAttachment(
        fileHandleForReading: nil, fileHandleForWriting: FileHandle(forWritingAtPath: c)!)
    cfg.serialPorts = [port]
}
do { try cfg.validate() } catch { log("invalid configuration: \(error)"); exit(1) }

let vm = VZVirtualMachine(configuration: cfg)
final class Watcher: NSObject, VZVirtualMachineDelegate {
    func guestDidStop(_ vm: VZVirtualMachine) { log("guest stopped"); exit(0) }
    func virtualMachine(_ vm: VZVirtualMachine, didStopWithError error: Error) {
        log("stopped with error: \(error)"); exit(1)
    }
}
let watcher = Watcher()
vm.delegate = watcher

let app = NSApplication.shared
app.setActivationPolicy(o.window ? .regular : .prohibited)
var view: VZVirtualMachineView?
if o.window || o.shots != nil {
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                     styleMask: [.titled], backing: .buffered, defer: false)
    let v = VZVirtualMachineView(frame: w.contentLayoutRect)
    v.virtualMachine = vm
    w.contentView = v
    w.title = "vzefi"
    w.makeKeyAndOrderFront(nil)
    view = v
}

func shoot(_ n: Int) {
    guard let dir = o.shots else { return }
    let name = String(format: "%@/vz-%03d.png", dir, n)
    // screencapture needs the screen-recording grant; the view snapshot doesn't.
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", "-o", "-l", String(view?.window?.windowNumber ?? 0), name]
    try? p.run(); p.waitUntilExit()
    if let v = view, !FileManager.default.fileExists(atPath: name),
       let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: name))
    }
}

log("starting: cpus=\(o.cpus) mem=\(o.mem)MiB")
vm.start { r in
    switch r {
    case .success: log("VM started")
    case .failure(let e): log("start failed: \(e)"); exit(1)
    }
}
var n = 0
Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in n += 5; shoot(n) }
Timer.scheduledTimer(withTimeInterval: o.seconds, repeats: false) { _ in
    log("time limit, state=\(vm.state.rawValue)"); shoot(9999); exit(0)
}
app.run()
