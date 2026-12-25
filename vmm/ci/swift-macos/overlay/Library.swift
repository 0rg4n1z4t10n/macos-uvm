@_exported import Darwin

public var S_IFMT: mode_t { 0o170000 }
public var S_IFIFO: mode_t { 0o010000 }
public var S_IFCHR: mode_t { 0o020000 }
public var S_IFDIR: mode_t { 0o040000 }
public var S_IFBLK: mode_t { 0o060000 }
public var S_IFREG: mode_t { 0o100000 }
public var S_IFLNK: mode_t { 0o120000 }
public var S_IFSOCK: mode_t { 0o140000 }
public var S_ISUID: mode_t { 0o4000 }
public var S_ISGID: mode_t { 0o2000 }
public var S_ISVTX: mode_t { 0o1000 }
public var S_IRWXU: mode_t { 0o700 }
public var S_IRUSR: mode_t { 0o400 }
public var S_IWUSR: mode_t { 0o200 }
public var S_IXUSR: mode_t { 0o100 }
public var S_IRWXG: mode_t { 0o070 }
public var S_IRGRP: mode_t { 0o040 }
public var S_IWGRP: mode_t { 0o020 }
public var S_IXGRP: mode_t { 0o010 }
public var S_IRWXO: mode_t { 0o007 }
public var S_IROTH: mode_t { 0o004 }
public var S_IWOTH: mode_t { 0o002 }
public var S_IXOTH: mode_t { 0o001 }

public var MAP_FAILED: UnsafeMutableRawPointer! { UnsafeMutableRawPointer(bitPattern: -1) }
public var SIG_DFL: sig_t? { nil }
public var SIG_IGN: sig_t { unsafeBitCast(1, to: sig_t.self) }
public var SIG_ERR: sig_t { unsafeBitCast(-1, to: sig_t.self) }
public var RTLD_NEXT: UnsafeMutableRawPointer! { UnsafeMutableRawPointer(bitPattern: -1) }
public var RTLD_DEFAULT: UnsafeMutableRawPointer! { UnsafeMutableRawPointer(bitPattern: -2) }
public var stdin: UnsafeMutablePointer<FILE>! { __stdinp }
public var stdout: UnsafeMutablePointer<FILE>! { __stdoutp }
public var stderr: UnsafeMutablePointer<FILE>! { __stderrp }

public func open(_ path: UnsafePointer<CChar>, _ flags: Int32) -> Int32 { shim_open(path, flags, 0) }
public func open(_ path: UnsafePointer<CChar>, _ flags: Int32, _ mode: mode_t) -> Int32 { shim_open(path, flags, mode) }
public func openat(_ folder: Int32, _ path: UnsafePointer<CChar>, _ flags: Int32) -> Int32 { shim_openat(folder, path, flags, 0) }
public func openat(_ folder: Int32, _ path: UnsafePointer<CChar>, _ flags: Int32, _ mode: mode_t) -> Int32 { shim_openat(folder, path, flags, mode) }
public func fcntl(_ fd: Int32, _ command: Int32) -> Int32 { shim_fcntl(fd, command, 0) }
public func fcntl(_ fd: Int32, _ command: Int32, _ value: Int32) -> Int32 { shim_fcntl(fd, command, Int(value)) }
public func fcntl(_ fd: Int32, _ command: Int32, _ value: UnsafeMutableRawPointer) -> Int32 { shim_fcntl(fd, command, Int(bitPattern: value)) }
public func ioctl(_ fd: Int32, _ request: UInt) -> Int32 { shim_ioctl(fd, request, 0) }
public func ioctl(_ fd: Int32, _ request: UInt, _ value: Int32) -> Int32 { shim_ioctl(fd, request, Int(value)) }
public func ioctl(_ fd: Int32, _ request: UInt, _ value: UnsafeMutableRawPointer) -> Int32 { shim_ioctl(fd, request, Int(bitPattern: value)) }

public func floor<T: FloatingPoint>(_ x: T) -> T { x.rounded(.down) }
public func ceil<T: FloatingPoint>(_ x: T) -> T { x.rounded(.up) }
public func round<T: FloatingPoint>(_ x: T) -> T { x.rounded() }
public func trunc<T: FloatingPoint>(_ x: T) -> T { x.rounded(.towardZero) }
public func fabs<T: FloatingPoint>(_ x: T) -> T { x.magnitude }
public func sqrt<T: FloatingPoint>(_ x: T) -> T { x.squareRoot() }
public func fmod<T: FloatingPoint>(_ x: T, _ y: T) -> T { x.truncatingRemainder(dividingBy: y) }
public func modf(_ x: Double) -> (Double, Double) {
    let whole = x.rounded(.towardZero)
    return (whole, x - whole)
}
public var CLOCK_REALTIME: clockid_t { _CLOCK_REALTIME }
public var CLOCK_MONOTONIC: clockid_t { _CLOCK_MONOTONIC }
public var CLOCK_MONOTONIC_RAW: clockid_t { _CLOCK_MONOTONIC_RAW }
public var CLOCK_UPTIME_RAW: clockid_t { _CLOCK_UPTIME_RAW }
public var TIOCGWINSZ: UInt { 0x40087468 }
public var TIOCSWINSZ: UInt { 0x80087467 }
public var TIOCSCTTY: UInt { 0x20007461 }

public var environ: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?> { _NSGetEnviron().pointee! }
