// uvm-vmm: the uvm backend for Intel hosts. Reads a uvm bundle and runs
// uvm-vmm-core (our hyperkit/bhyve VMM on Hypervisor.framework) with bhyve
// UEFI + OpenCore, then serves uvm's control socket.
//
//   uvm-vmm run --bundle DIR --control SOCKET [--share TAG=PATH[:ro]]... [--graphics] [--recovery]
//
// Bundle: config.json (uvm VMConfig), disk.img (raw), and optionally firmware/
// with fw.fd (bhyve UEFI) and opencore.img (FAT image with OpenCore); without
// them the installed firmware is used and an OpenCore image is made per memory size. Console goes to
// stdout (uvm's vm.log). Control commands: STATUS, STOP (ACPI power button),
// KILL, PAUSE/RESUME (PAUSE answers OK once the processors stand still and the disks' requests are written),
// AGENT (byte pipe to uvm-agent on guest vsock port 7070).
import Darwin
import Foundation

func die(_ msg: String, _ code: Int32 = 1) -> Never {
    FileHandle.standardError.write("uvm-vmm: \(msg)\n".data(using: .utf8)!)
    exit(code)
}

var args = Array(CommandLine.arguments.dropFirst())
// uvm asks which optional features this backend has (words: agent shares graphics recovery).
if args.first == "features" { print(""); exit(0) }
guard args.first == "run" else { die("usage: uvm-vmm run --bundle DIR --control SOCKET [--share TAG=PATH[:ro]]... [--graphics] [--recovery]", 2) }
args.removeFirst()
var bundle = "", control = "", graphics = false, recovery = false
var shares: [String] = []
while !args.isEmpty {
    let a = args.removeFirst()
    switch a {
    case "--bundle": bundle = args.removeFirst()
    case "--control": control = args.removeFirst()
    case "--share": shares.append(args.removeFirst())
    case "--graphics": graphics = true
    case "--recovery": recovery = true
    default: die("unknown option \(a)", 2)
    }
}
guard !bundle.isEmpty, !control.isEmpty else { die("--bundle and --control are required", 2) }
if !shares.isEmpty { FileHandle.standardError.write("uvm-vmm: shares are not supported yet; ignoring \(shares)\n".data(using: .utf8)!) }
if recovery { die("--recovery is not supported by the vmm backend yet") }

struct Config: Decodable {
    var arch: String
    var cpuCount: Int
    var memorySize: UInt64
    var display: Display?
    struct Display: Decodable { var width: Int; var height: Int }
}
let dir = URL(fileURLWithPath: bundle)
guard let data = try? Data(contentsOf: dir.appendingPathComponent("config.json")),
      let cfg = try? JSONDecoder().decode(Config.self, from: data) else { die("cannot read \(bundle)/config.json") }
guard cfg.arch == "amd64" else { die("the vmm backend runs amd64 guests; this image is \(cfg.arch)") }

let fm = FileManager.default
let me = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
let core = ProcessInfo.processInfo.environment["UVM_VMM_CORE"]
    ?? me.deletingLastPathComponent().appendingPathComponent("uvm-vmm-core").path
guard fm.isExecutableFile(atPath: core) else { die("\(core) is missing") }
// Firmware: the bundle's own if it has one, else what the PKG installed next
// to this program (libexec/macos-uvm/firmware/BHYVE.fd, libexec/macos-uvm/opencore/EFI).
let libexec = me.deletingLastPathComponent()
func pick(_ inBundle: String, _ installed: String) -> String {
    let b = dir.appendingPathComponent(inBundle).path
    return fm.fileExists(atPath: b) ? b : libexec.appendingPathComponent(installed).path
}
let fw = pick("firmware/fw.fd", "firmware/BHYVE.fd")
let disk = dir.appendingPathComponent("disk.img").path
for f in [fw, disk] where !fm.fileExists(atPath: f) { die("\(f) is missing") }
let run = fm.temporaryDirectory.appendingPathComponent("uvm-vmm-\(getpid())")
try? fm.createDirectory(at: run, withIntermediateDirectories: true)
let vsockDir = run.appendingPathComponent("vsock").path
try? fm.createDirectory(atPath: vsockDir, withIntermediateDirectories: true)
let memoryMB = Int(cfg.memorySize >> 20)
let oc: String = {
    let b = dir.appendingPathComponent("firmware/opencore.img").path
    if fm.fileExists(atPath: b) { return b }
    let template = libexec.appendingPathComponent("opencore.img")
    if fm.fileExists(atPath: template.path) { return openCoreFromTemplate(template, memoryMB: memoryMB) }
    return openCoreImage(tree: libexec.appendingPathComponent("opencore"), memoryMB: memoryMB)
}()

// The PKG's opencore.img carries placeholder memory sizes (mkopencore.py
// --memory-template); a clone of it with the sizes written over them in place,
// padded with spaces so the FAT file keeps its length, costs no time.
func openCoreFromTemplate(_ template: URL, memoryMB: Int) -> String {
    let img = run.appendingPathComponent("opencore.img")
    try? fm.removeItem(at: img)
    guard (try? fm.copyItem(at: template, to: img)) != nil,
          let fh = FileHandle(forUpdatingAtPath: img.path) else { die("cannot copy \(template.path)") }
    let data = fh.readDataToEndOfFile()
    for (placeholder, value) in [("999999", memoryMB), ("99999999999999", memoryMB << 20)] {
        let find = Data("<integer>\(placeholder)</integer>".utf8)
        let repl = "<integer>\(value)</integer>"
        guard let r = data.range(of: find), repl.utf8.count <= find.count else { die("\(template.path) has no memory placeholder \(placeholder)") }
        fh.seek(toFileOffset: UInt64(r.lowerBound))
        fh.write(Data((repl + String(repeating: " ", count: find.count - repl.utf8.count)).utf8))
    }
    fh.closeFile()
    return img.path
}

// boot.efi takes the RAM size from SMBIOS, and bhyve's tables don't give it
// one macOS accepts (XNU panics in PHYSMAP_PTOV); OpenCore's CustomMemory
// does. One FAT image per memory size, cached.
func openCoreImage(tree: URL, memoryMB: Int) -> String {
    let src = tree.appendingPathComponent("EFI/OC/config.plist")
    guard let plistData = try? Data(contentsOf: src) else { die("\(src.path) is missing") }
    let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("macos-uvm")
    try? fm.createDirectory(at: caches, withIntermediateDirectories: true)
    var h: UInt64 = 1469598103934665603
    for b in plistData { h = (h ^ UInt64(b)) &* 1099511628211 }
    let img = caches.appendingPathComponent(String(format: "opencore-%016llx-%d.img", h, memoryMB))
    if fm.fileExists(atPath: img.path) { return img.path }

    guard var cfg = (try? PropertyListSerialization.propertyList(from: plistData, options: .mutableContainersAndLeaves, format: nil)) as? [String: Any]
    else { die("cannot parse \(src.path)") }
    var pi = cfg["PlatformInfo"] as? [String: Any] ?? [:]
    pi["CustomMemory"] = true
    pi["UpdateSMBIOS"] = true
    pi["Memory"] = [
        "DataWidth": 64, "ErrorCorrection": 3, "FormFactor": 9, "MaxCapacity": memoryMB << 20,
        "TotalWidth": 64, "Type": 26, "TypeDetail": 128,
        "Devices": [["AssetTag": "", "BankLocator": "BANK 0", "DeviceLocator": "DIMM 0",
                     "Manufacturer": "uvm", "PartNumber": "uvm-ram", "SerialNumber": "0",
                     "Size": memoryMB, "Speed": 2666]],
    ] as [String: Any]
    cfg["PlatformInfo"] = pi

    let stage = fm.temporaryDirectory.appendingPathComponent("uvm-oc-\(getpid())")
    try? fm.removeItem(at: stage)
    do {
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        try fm.copyItem(at: tree.appendingPathComponent("EFI"), to: stage.appendingPathComponent("EFI"))
        let out = try PropertyListSerialization.data(fromPropertyList: cfg, format: .xml, options: 0)
        try out.write(to: stage.appendingPathComponent("EFI/OC/config.plist"))
    } catch { die("cannot stage OpenCore: \(error)") }
    let tmpImg = caches.appendingPathComponent("opencore-\(getpid()).tmp")
    let hd = Process()
    hd.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
    hd.arguments = ["create", "-quiet", "-fs", "MS-DOS", "-volname", "OPENCORE", "-size", "64m",
                    "-layout", "GPTSPUD", "-format", "UDTO", "-srcfolder", stage.path, tmpImg.path]
    do { try hd.run() } catch { die("cannot run hdiutil: \(error)") }
    hd.waitUntilExit()
    try? fm.removeItem(at: stage)
    let made = tmpImg.appendingPathExtension("cdr")
    guard hd.terminationStatus == 0, (try? fm.moveItem(at: made, to: img)) != nil else { die("cannot build the OpenCore image") }
    return img.path
}


let w = cfg.display?.width ?? 1280, h = cfg.display?.height ?? 800
var coreArgs = ["-A", "-H", "-P", "-u", "-w",
                "-c", String(cfg.cpuCount), "-m", "\(cfg.memorySize >> 20)M",
                "-s", "0:0,hostbridge",
                "-s", "2,ahci-hd,\(oc)", "-s", "3,ahci-hd,\(disk)",
                "-s", "4,fbuf,w=\(w),h=\(h)",
                "-s", "5,virtio-sock,guest_cid=3,path=\(vsockDir)",
                "-s", "31,lpc", "-l", "com1,stdio",
                "-f", "bootrom,\(fw)"]
if graphics { FileHandle.standardError.write("uvm-vmm: no window yet; the framebuffer is headless\n".data(using: .utf8)!) }

let pausedFile = run.appendingPathComponent("paused").path
let proc = Process()
proc.executableURL = URL(fileURLWithPath: core)
proc.arguments = coreArgs
proc.environment = ProcessInfo.processInfo.environment.merging(["UVM_VMM_PAUSED": pausedFile]) { _, b in b }
// The core polls stdin with kqueue, which rejects /dev/null; give it a pipe.
let stdinPipe = Pipe()
proc.standardInput = stdinPipe
var cleanStop = false
var proc_pid: pid_t = 0
proc.terminationHandler = { p in
    unlink(control)
    try? fm.removeItem(at: run)
    let st = p.terminationStatus
    // hyperkit exits 0..2 for poweroff/reset/halt; treat a requested stop as clean.
    exit(cleanStop || st <= 2 ? 0 : st)
}
do { try proc.run() } catch { die("cannot start \(core): \(error)") }
proc_pid = proc.processIdentifier
signal(SIGTERM) { _ in kill(proc_pid, SIGTERM) }

// Control socket.
unlink(control)
let lfd = socket(AF_UNIX, SOCK_STREAM, 0)
var addr = sockaddr_un()
addr.sun_family = sa_family_t(AF_UNIX)
withUnsafeMutableBytes(of: &addr.sun_path) { p in
    let b = Array(control.utf8.prefix(p.count - 1))
    p.copyBytes(from: b)
}
let alen = socklen_t(MemoryLayout<sockaddr_un>.size)
guard withUnsafePointer(to: &addr, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(lfd, $0, alen) } }) == 0,
      listen(lfd, 8) == 0 else { die("cannot listen on \(control)") }

func readLine(_ fd: Int32) -> String {
    var out = [UInt8](), c: UInt8 = 0
    while read(fd, &c, 1) == 1, c != 10 { out.append(c) }
    return String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespaces)
}
func say(_ fd: Int32, _ s: String) { let b = Array((s + "\n").utf8); _ = write(fd, b, b.count) }

func pipe(_ a: Int32, _ b: Int32) {
    for (src, dst) in [(a, b), (b, a)] {
        Thread.detachNewThread {
            var buf = [UInt8](repeating: 0, count: 65536)
            while true {
                let n = read(src, &buf, buf.count)
                if n <= 0 { break }
                var off = 0
                while off < n { let m = write(dst, &buf[off], n - off); if m <= 0 { break }; off += m }
            }
            shutdown(dst, SHUT_WR)
        }
    }
}

func agentConnection() -> Int32? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    var a = sockaddr_un()
    a.sun_family = sa_family_t(AF_UNIX)
    let path = vsockDir + "/connect"
    withUnsafeMutableBytes(of: &a.sun_path) { p in p.copyBytes(from: Array(path.utf8.prefix(p.count - 1))) }
    let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, alen) } }
    if ok != 0 { close(fd); return nil }
    let hello = Array(String(format: "%08x.%08x\n", 3, 7070).utf8)
    _ = write(fd, hello, hello.count)
    return fd
}

while true {
    let cfd = accept(lfd, nil, nil)
    if cfd < 0 { continue }
    switch readLine(cfd) {
    case "STATUS": say(cfd, proc.isRunning ? "running" : "stopped"); close(cfd)
    case "STOP": cleanStop = true; kill(proc_pid, SIGTERM); say(cfd, "OK"); close(cfd)
    case "KILL": cleanStop = true; kill(proc_pid, SIGQUIT); say(cfd, "OK"); close(cfd)  // core powers off; SIGKILL can leave vCPUs stuck
    case "PAUSE":
        // OK only once the core says its processors stand still and every disk request is written, so the disk can be copied.
        unlink(pausedFile)
        if kill(proc_pid, SIGUSR1) != 0 { say(cfd, "ERR \(String(cString: strerror(errno)))"); close(cfd); break }
        var waited = 0
        while !fm.fileExists(atPath: pausedFile) && waited < 8000 { usleep(10_000); waited += 10 }
        say(cfd, fm.fileExists(atPath: pausedFile) ? "OK" : "ERR the VM didn't come to rest; its disk may still change")
        close(cfd)
    case "RESUME": say(cfd, kill(proc_pid, SIGUSR2) == 0 ? "OK" : "ERR \(String(cString: strerror(errno)))"); close(cfd)
    case "AGENT":
        if let gfd = agentConnection() { say(cfd, "OK"); pipe(cfd, gfd) } else { say(cfd, "ERR guest vsock not reachable"); close(cfd) }
    case let other: say(cfd, "ERR unknown command \(other)"); close(cfd)
    }
}
