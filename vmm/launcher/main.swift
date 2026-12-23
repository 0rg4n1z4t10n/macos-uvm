// uvm-vmm: the uvm backend for Intel hosts. Reads a uvm bundle and runs
// uvm-vmm-core (our hyperkit/bhyve VMM on Hypervisor.framework) with bhyve
// UEFI + OpenCore, then serves uvm's control socket.
//
//   uvm-vmm run --bundle DIR --control SOCKET [--share TAG=PATH[:ro]]... [--graphics] [--recovery]
//
// Bundle: config.json (uvm VMConfig), disk.img (raw), and firmware/ with
// fw.fd (bhyve UEFI) and opencore.img (FAT image with OpenCore). Console goes to
// stdout (uvm's vm.log). Control commands: STATUS, STOP (ACPI power button),
// KILL, PAUSE/RESUME (the whole VMM process is stopped, so the disk is quiet),
// AGENT (byte pipe to uvm-agent on guest vsock port 7070).
import Darwin
import Foundation

func die(_ msg: String, _ code: Int32 = 1) -> Never {
    FileHandle.standardError.write("uvm-vmm: \(msg)\n".data(using: .utf8)!)
    exit(code)
}

var args = Array(CommandLine.arguments.dropFirst())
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
let fw = dir.appendingPathComponent("firmware/fw.fd").path
let oc = dir.appendingPathComponent("firmware/opencore.img").path
let disk = dir.appendingPathComponent("disk.img").path
for f in [fw, oc, disk] where !fm.fileExists(atPath: f) { die("\(f) is missing") }

let run = fm.temporaryDirectory.appendingPathComponent("uvm-vmm-\(getpid())")
try? fm.createDirectory(at: run, withIntermediateDirectories: true)
let vsockDir = run.appendingPathComponent("vsock").path
try? fm.createDirectory(atPath: vsockDir, withIntermediateDirectories: true)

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

let proc = Process()
proc.executableURL = URL(fileURLWithPath: core)
proc.arguments = coreArgs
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
    case "PAUSE": say(cfd, kill(proc_pid, SIGUSR1) == 0 ? "OK" : "ERR \(String(cString: strerror(errno)))"); close(cfd)
    case "RESUME": say(cfd, kill(proc_pid, SIGUSR2) == 0 ? "OK" : "ERR \(String(cString: strerror(errno)))"); close(cfd)
    case "AGENT":
        if let gfd = agentConnection() { say(cfd, "OK"); pipe(cfd, gfd) } else { say(cfd, "ERR guest vsock not reachable"); close(cfd) }
    case let other: say(cfd, "ERR unknown command \(other)"); close(cfd)
    }
}
