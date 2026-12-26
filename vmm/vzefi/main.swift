// vzefi: boot a VM with Virtualization.framework's EFI boot loader (works on
// Intel and Apple silicon hosts) and record what happens. Used to test whether
// Apple's own VMM can run OpenCore and an x86_64 macOS guest on Intel Macs.
//
// vzefi --vars FILE [--disk PATH[,ro][,nvme|,usb|,virtio]]... [--console FILE] [--console-in FILE]
//       [--cpus N] [--mem MiB] [--seconds N] [--shots DIR] [--window]
//       [--rom FILE] [--vnc PORT] [--gdb PORT] [--panic] [--gfx virtio|linear|both|none]
//
// Private SPI (from Virtualization.framework's own classes, as listed by
// Code-Hex/vz's generated bindings): --rom replaces VZ's EFI ROM
// (-[VZEFIBootLoader _setROMImageURL:]), --vnc starts _VZVNCServer without
// authentication on localhost, --gdb attaches _VZGDBDebugStubConfiguration,
// --panic adds _VZPvPanicDeviceConfiguration.
import AppKit
import Foundation
import Virtualization

struct Opts {
    var vars = "efivars.bin"
    var disks: [(String, Bool, String)] = []
    var console: String?
    var consoleIn: String?
    var cpus = 4
    var mem: UInt64 = 4096
    var seconds = 120.0
    var shots: String?
    var window = false
    var rom: String?
    var vnc: UInt16?
    var gdb: UInt16?
    var panic = false
    var gfx = "virtio"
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
        case "--console-in": o.consoleIn = it.next()!
        case "--cpus": o.cpus = Int(it.next()!)!
        case "--mem": o.mem = UInt64(it.next()!)!
        case "--seconds": o.seconds = Double(it.next()!)!
        case "--shots": o.shots = it.next()!
        case "--window": o.window = true
        case "--rom": o.rom = it.next()!
        case "--vnc": o.vnc = UInt16(it.next()!)!
        case "--gdb": o.gdb = UInt16(it.next()!)!
        case "--panic": o.panic = true
        case "--gfx": o.gfx = it.next()!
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
if let rom = o.rom {
    let sel = NSSelectorFromString("_setROMImageURL:")
    guard loader.responds(to: sel) else { log("this VZ has no _setROMImageURL:"); exit(1) }
    loader.perform(sel, with: URL(fileURLWithPath: rom))
    log("EFI ROM: \(rom)")
}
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

// --gfx virtio | linear (private _VZLinearFramebufferGraphicsDeviceConfiguration) | both | none
var gfxDevices: [VZGraphicsDeviceConfiguration] = []
if o.gfx == "virtio" || o.gfx == "both" {
    let gfx = VZVirtioGraphicsDeviceConfiguration()
    gfx.scanouts = [VZVirtioGraphicsScanoutConfiguration(widthInPixels: 1280, heightInPixels: 800)]
    gfxDevices.append(gfx)
}
if o.gfx == "linear" || o.gfx == "both" {
    if let c = NSClassFromString("_VZLinearFramebufferGraphicsDeviceConfiguration") as? NSObject.Type,
       let lin = c.init() as? VZGraphicsDeviceConfiguration {
        gfxDevices.append(lin)
        log("linear framebuffer device")
    } else { log("no _VZLinearFramebufferGraphicsDeviceConfiguration") }
}
cfg.graphicsDevices = gfxDevices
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
        fileHandleForReading: o.consoleIn.flatMap { FileHandle(forReadingAtPath: $0) },
        fileHandleForWriting: FileHandle(forWritingAtPath: c)!)
    cfg.serialPorts = [port]
}
// Private objects that take scalar arguments: call through the IMP.
func privateObject(_ cls: String, _ initSel: String, port: UInt16? = nil) -> NSObject? {
    guard let c = NSClassFromString(cls) as? NSObject.Type else { log("no class \(cls)"); return nil }
    let obj = c.perform(NSSelectorFromString("alloc")).takeUnretainedValue() as! NSObject
    let sel = NSSelectorFromString(initSel)
    guard obj.responds(to: sel) else { log("\(cls) has no \(initSel)"); return nil }
    if let p = port {
        typealias F = @convention(c) (AnyObject, Selector, UInt16) -> AnyObject?
        let f = unsafeBitCast(obj.method(for: sel), to: F.self)
        return f(obj, sel, p) as? NSObject
    }
    return obj.perform(sel).takeUnretainedValue() as? NSObject
}
if let p = o.gdb, let stub = privateObject("_VZGDBDebugStubConfiguration", "initWithPort:", port: p) {
    cfg.perform(NSSelectorFromString("_setDebugStub:"), with: stub)
    log("gdb stub on port \(p)")
}
if o.panic, let dev = privateObject("_VZPvPanicDeviceConfiguration", "init") {
    cfg.perform(NSSelectorFromString("_setPanicDevice:"), with: dev)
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

var vncServer: NSObject?
if let p = o.vnc, let sec = privateObject("_VZVNCNoSecuritySecurityConfiguration", "init"),
   let c = NSClassFromString("_VZVNCServer") as? NSObject.Type {
    let obj = c.perform(NSSelectorFromString("alloc")).takeUnretainedValue() as! NSObject
    let sel = NSSelectorFromString("initWithPort:queue:securityConfiguration:")
    typealias F = @convention(c) (AnyObject, Selector, UInt16, DispatchQueue, AnyObject) -> AnyObject?
    let f = unsafeBitCast(obj.method(for: sel), to: F.self)
    if let srv = f(obj, sel, p, DispatchQueue.main, sec) as? NSObject {
        srv.perform(NSSelectorFromString("setVirtualMachine:"), with: vm)
        srv.perform(NSSelectorFromString("start"))
        vncServer = srv
        log("VNC on port \(p)")
    }
}
log("starting: cpus=\(o.cpus) mem=\(o.mem)MiB")
vm.start { r in
    switch r {
    case .success: log("VM started")
    case .failure(let e):
        let ns = e as NSError
        log("start failed: \(ns.domain) \(ns.code): \(ns.localizedDescription) | \(ns.localizedFailureReason ?? "") | \(ns.userInfo)")
        exit(1)
    }
}
var n = 0
Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in n += 5; shoot(n) }
Timer.scheduledTimer(withTimeInterval: o.seconds, repeats: false) { _ in
    log("time limit, state=\(vm.state.rawValue)"); shoot(9999); exit(0)
}
app.run()
